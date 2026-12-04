# api.rb
#
# JSON API for the iOS app. Mounted at /api (see config.ru).
require_relative 'config/environment'
require 'sinatra/base'
require 'sinatra/namespace'
require 'time'

class TramsApi < Sinatra::Base
  register Sinatra::Namespace

  configure do
    set :method_override, true
  end

  before do
    if request.media_type == 'application/json'
      body = request.body.read
      JSON.parse(body).each { |k, v| params[k] = v } unless body.empty?
    end
  end

  before '/*' do
    next if ['/auth/login', '/auth/google', '/auth/apple'].include?(request.path_info)

    token = request.env['HTTP_AUTHORIZATION']&.sub(/^Bearer /, '')
    halt 401, { error: "Unauthorized" }.to_json if token.nil? || token.empty?

    @token = token
    @api_token = ApiToken.find_by(token_digest: ApiToken.digest(token))
    halt 401, { error: "Unauthorized" }.to_json unless @api_token
    @current_user = @api_token.user
  end

  helpers do
    def iso8601_with_offset?(value)
      return false unless value.to_s.match?(/(Z|[+-]\d{2}:?\d{2})\z/)

      Time.iso8601(value.to_s)
      true
    rescue ArgumentError
      false
    end
  end

  namespace '/auth' do
    post '/login' do
      email = params[:email]&.downcase
      password = params[:password]

      halt 400, { error: "Missing email or password" }.to_json if email.nil? || password.nil?

      user = User.find_by(email: email)
      if user.nil? || !user.password_set
        halt 401, { error: "Wrong username/password" }.to_json
      end

      if !user.authenticate(password)
        halt 401, { error: "Wrong username/password" }.to_json
      end

      {
        "token": user.generate_token,
        "user": user.to_api_hash
      }.to_json
    end

    post '/google' do
      id_token = params[:id_token]
      halt 400, { error: "Missing id_token" }.to_json if id_token.nil? || id_token.empty?

      begin
        user = User.from_google_id_token(id_token)
      rescue Google::Auth::IDTokens::VerificationError
        halt 401, { error: "Invalid Google Token" }.to_json
      rescue User::GoogleEmailNotVerifiedError
        halt 401, { error: "Email not verified" }.to_json
      end

      {
        token: user.generate_token,
        user: user.to_api_hash
      }.to_json
    end

    post '/link_google' do
      id_token = params[:id_token]
      halt 400, { error: "Missing id_token" }.to_json if id_token.nil? || id_token.empty?


      begin
        user = User.link_google_id_token(id_token, @current_user)
      rescue Google::Auth::IDTokens::VerificationError
        halt 401, { error: "Invalid Google Token" }.to_json
      rescue User::GoogleEmailNotVerifiedError
        halt 401, { error: "Email not verified" }.to_json
      rescue User::GoogleAccountAlreadyLinkedError
        halt 400, { error: "Google account already linked" }.to_json
      end

      {
        token: @token,
        user: user.to_api_hash
      }.to_json
    end

    post '/apple' do
      id_token = params[:id_token].to_s
      nonce = params[:nonce].to_s
      halt 400, { error: "Missing id_token or nonce" }.to_json if id_token.empty? || nonce.empty?

      begin
        user = User.from_apple_id_token(id_token, nonce, name: params[:name], authorization_code: params[:authorization_code])
      rescue User::AppleVerificationError
        halt 401, { error: "Invalid Apple token" }.to_json
      rescue User::AppleEmailMissingError
        halt 401, { error: "Email not verified" }.to_json
      end

      {
        token: user.generate_token,
        user: user.to_api_hash
      }.to_json
    end

    delete '/logout' do
      @api_token.destroy
      status 204
    end

  end

  get '/trams' do
    # return a flat list of all trams.
    # should have:
    # id, number, name?, description?, model (id, name), linesSeenOn (list of strings)

    trams = Tram.includes(:model).to_a
    lines_by_tram = Tram.lines_by_frequency(trams.map(&:id))
    trams.map { |tram| tram.to_api_hash(lines_by_tram.fetch(tram.id, [])) }.to_json
  end

  get '/me' do
    # Returns logged in user and some stats
    # id, name, email, riddenTramIds (list of tram ids), stats (rideCount, riddenLineCount, riddenTramCount, totalTramCount, ridesThisWeek)

    @current_user.to_api_hash.to_json
  end

  delete '/me' do
    @current_user.destroy!
    status 204
  end

  patch '/me/password' do
    # params: currentPassword (only if the user has set a password), newPassword, newPasswordConfirmation
    # returns: { user }
    new_password = params['newPassword'].to_s
    confirmation = params['newPasswordConfirmation'].to_s

    # 422 rather than 401, so the app doesn't treat a typo as an expired token
    if @current_user.password_set && !@current_user.authenticate(params['currentPassword'].to_s)
      halt 422, { error: "Nuvarande lösenord stämmer inte", code: "wrong_password" }.to_json
    end

    # has_secure_password silently ignores an empty password, so it has to be rejected here
    halt 422, { error: "Ange ett nytt lösenord", code: "missing_password" }.to_json if new_password.empty?

    if new_password != confirmation
      halt 422, { error: "De nya lösenorden matchar inte", code: "password_mismatch" }.to_json
    end

    if @current_user.update(password: new_password, password_confirmation: confirmation, password_set: true)
      { user: @current_user.to_api_hash }.to_json
    else
      halt 422, { error: @current_user.errors.full_messages.join(", "), code: "validation_failed" }.to_json
    end
  end

  get '/me/stats' do
    # Returns the user's stats
    # rideCount, riddenLineCount, riddenTramCount, totalTramCount, ridesThisWeek
    @current_user.stats.to_json
  end

  get '/me/rides' do
    # Returns the user's rides as a flat list
    # id, tram, line, occuredAt
    limit = params['limit'] || 10
    halt 400, { error: "Limit must be a positive integer" }.to_json unless limit.to_s.match?(/\A\d+\z/)

    rides = @current_user.rides
                         .includes(tram: :model)
                         .order(ridden_on: :desc)
                         .order(Arel.sql('ridden_at DESC NULLS LAST'), id: :desc)
                         .limit(limit)
                         .to_a
    lines_by_tram = Tram.lines_by_frequency(rides.map(&:tram_id))
    rides.map { |ride| ride.to_api_hash(lines_by_tram) }.to_json
  end

  post '/rides' do
    # params: tramId, lineNumber, riddenOn, riddenAt (optional, ISO 8601 with offset)
    # returns: { ride, user }

    tram_id = params['tramId']
    line_number = params['lineNumber']
    ridden_on = params['riddenOn']
    ridden_at = params['riddenAt']

    # Checked here because Active Record turns an unparseable time into nil without complaint
    unless ridden_at.nil? || iso8601_with_offset?(ridden_at)
      halt 422, { error: "Ogiltig tidpunkt", code: "invalid_ridden_at" }.to_json
    end

    halt 422, { error: "Ogiltig spårvagn", code: "invalid_tram" }.to_json unless Tram.exists?(tram_id)

    ride = Ride.new(tram_id: tram_id, user_id: @current_user.id, line: line_number,
                    ridden_on: ridden_on, ridden_at: ridden_at)

    if ride.save
      { ride: ride.to_api_hash, user: @current_user.to_api_hash }.to_json
    else
      halt 422, { error: ride.errors.full_messages.join(", "), code: "validation_failed" }.to_json
    end
  end

  delete '/rides/:id' do
    ride = Ride.find_by(id: params['id'], user: @current_user)
    halt 404, { error: "Ride not found" }.to_json unless ride

    ride.destroy
    status 200
    { user: @current_user.to_api_hash }.to_json
  end
end
