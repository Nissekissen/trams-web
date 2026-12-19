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
    set :host_authorization, permitted_hosts: DEV_PERMITTED_HOSTS if APP_ENV == 'development'
  end

  before do
    content_type :json
    next unless request.media_type == 'application/json'

    body = request.body&.read.to_s
    next if body.empty?

    begin
      data = JSON.parse(body)
    rescue JSON::ParserError
      data = nil
    end
    error!(400, 'invalid_json', 'Ogiltig förfrågan') unless data.is_a?(Hash)

    data.each { |key, value| params[key] = value }
  end

  before '/*' do
    next if ['/auth/login', '/auth/google', '/auth/apple', '/meta'].include?(request.path_info)

    token = request.env['HTTP_AUTHORIZATION']&.sub(/^Bearer /, '')
    error!(401, 'unauthorized', 'Du är inte inloggad') if token.nil? || token.empty?

    @token = token
    @api_token = ApiToken.find_by(token_digest: ApiToken.digest(token))
    error!(401, 'unauthorized', 'Du är inte inloggad') unless @api_token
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

    def error!(status, code, message)
      halt status, { error: message, code: code }.to_json
    end
  end

  namespace '/auth' do
    post '/login' do
      email = params[:email]&.downcase
      password = params[:password]

      error!(400, 'missing_fields', 'Ange e-post och lösenord') if email.nil? || password.nil?

      user = User.find_by(email: email)
      if user.nil? || !user.password_set
        error!(401, 'invalid_credentials', 'Fel e-post eller lösenord')
      end

      if !user.authenticate(password)
        error!(401, 'invalid_credentials', 'Fel e-post eller lösenord')
      end

      {
        "token": user.generate_token,
        "user": user.to_api_hash
      }.to_json
    end

    post '/google' do
      id_token = params[:id_token]
      error!(400, 'missing_fields', 'Inloggningsuppgifter saknas') if id_token.nil? || id_token.empty?

      begin
        user = User.from_google_id_token(id_token)
      rescue Google::Auth::IDTokens::VerificationError
        error!(401, 'invalid_google_token', 'Ogiltig Google-inloggning')
      rescue User::GoogleEmailNotVerifiedError
        error!(401, 'email_not_verified', 'E-postadressen är inte verifierad')
      end

      {
        token: user.generate_token,
        user: user.to_api_hash
      }.to_json
    end

    post '/link_google' do
      id_token = params[:id_token]
      error!(400, 'missing_fields', 'Inloggningsuppgifter saknas') if id_token.nil? || id_token.empty?

      begin
        user = User.link_google_id_token(id_token, @current_user)
      rescue Google::Auth::IDTokens::VerificationError
        error!(422, 'invalid_google_token', 'Ogiltig Google-inloggning')
      rescue User::GoogleEmailNotVerifiedError
        error!(422, 'email_not_verified', 'E-postadressen är inte verifierad')
      rescue User::GoogleAccountAlreadyLinkedError
        error!(400, 'google_already_linked', 'Google-kontot är redan länkat')
      end

      {
        token: @token,
        user: user.to_api_hash
      }.to_json
    end

    post '/apple' do
      id_token = params[:id_token].to_s
      nonce = params[:nonce].to_s
      error!(400, 'missing_fields', 'Inloggningsuppgifter saknas') if id_token.empty? || nonce.empty?

      begin
        user = User.from_apple_id_token(id_token, nonce, name: params[:name], authorization_code: params[:authorization_code])
      rescue User::AppleVerificationError
        error!(401, 'invalid_apple_token', 'Ogiltig Apple-inloggning')
      rescue User::AppleEmailMissingError
        error!(401, 'email_not_verified', 'E-postadressen är inte verifierad')
      end

      {
        token: user.generate_token,
        user: user.to_api_hash
      }.to_json
    end

    post '/link_apple' do
      id_token = params[:id_token].to_s
      nonce = params[:nonce].to_s
      error!(400, 'missing_fields', 'Inloggningsuppgifter saknas') if id_token.empty? || nonce.empty?

      begin
        user = User.link_apple_id_token(id_token, nonce, @current_user, authorization_code: params[:authorization_code])
      rescue User::AppleVerificationError
        error!(422, 'invalid_apple_token', 'Ogiltig Apple-inloggning')
      rescue User::AppleAccountAlreadyLinkedError
        error!(400, 'apple_already_linked', 'Apple-kontot är redan länkat')
      end

      {
        token: @token,
        user: user.to_api_hash
      }.to_json
    end

    delete '/logout' do
      @api_token.destroy
      status 204
    end

  end

  # Public, so the app can check it before login. Raise MIN_APP_VERSION to force an update.
  get '/meta' do
    min_version = ENV['MIN_APP_VERSION'].to_s
    { minAppVersion: min_version.empty? ? '0.0.0' : min_version }.to_json
  end

  get '/trams' do
    # return a flat list of all trams.
    # should have:
    # id, number, name?, description?, model (id, name), linesSeenOn (lines, most frequent first),
    # lineCounts ([{ line, rides }], same order; totals across all users, never who rode)

    trams = Tram.includes(:model).to_a
    counts_by_tram = Tram.line_counts_by_tram(trams.map(&:id))
    trams.map { |tram| tram.to_api_hash(counts_by_tram.fetch(tram.id, [])) }.to_json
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
      @current_user.api_tokens.where.not(id: @api_token.id).destroy_all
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
    error!(400, 'invalid_limit', 'Ogiltig gräns') unless limit.to_s.match?(/\A\d+\z/)

    rides = @current_user.rides
                         .order(ridden_on: :desc)
                         .order(Arel.sql('ridden_at DESC NULLS LAST'), id: :desc)
                         .limit(limit)
                         .to_a
    rides.map(&:to_api_hash).to_json
  end

  post '/rides' do
    # params: tramId, line, riddenOn, riddenAt (optional, ISO 8601 with offset)
    # returns: { ride, user }

    tram_id = params['tramId']
    line_number = params['line']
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
    error!(404, 'ride_not_found', 'Resan hittades inte') unless ride

    ride.destroy
    status 200
    { user: @current_user.to_api_hash }.to_json
  end
end
