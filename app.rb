# app.rb
require_relative 'config/environment'
require 'sinatra/base'
require 'sinatra/namespace'
require 'securerandom'

class TramsApp < Sinatra::Base
  helpers ComponentHelpers, DateHelpers
  register Sinatra::Namespace

  configure do
    set :views, File.join(ROOT, 'views')
    set :public_folder, File.join(ROOT, 'public')
    set :method_override, true
    enable :sessions
    # In production, a missing SESSION_SECRET must crash the boot, not silently
    # mint a fresh one — a fresh secret invalidates every signed session cookie,
    # logging everyone out on every restart/deploy. Dev/test keep the random
    # fallback since no persistent secret is configured for them.
    set :session_secret, APP_ENV == 'production' ? ENV.fetch('SESSION_SECRET') : ENV.fetch('SESSION_SECRET') { SecureRandom.hex(64) }
    set :sessions, expire_after: 60 * 60 * 24 * 30,
                   same_site: :lax,
                   httponly: true,
                   secure: APP_ENV == 'production'
    set :protection, use: [:authenticity_token], reaction: :deny unless APP_ENV == 'test'
    
    if APP_ENV == 'development'
      set :host_authorization, permitted_hosts: DEV_PERMITTED_HOSTS
    end
  end

  # ---------------------------------------------------------------
  # Helpers
  # ---------------------------------------------------------------
  helpers do
    def h(text)
      Rack::Utils.escape_html(text.to_s)
    end

    def initials(name)
      name.to_s.split.first(2).map { |word| word[0] }.join.upcase
    end

    def current_user
      @current_user ||= User.find_by(id: session[:user_id])
    end

    def logged_in?
      !current_user.nil?
    end

    def require_login
      redirect '/login' unless logged_in?
    end

    def csrf_token
      Rack::Protection::AuthenticityToken.token(session)
    end

    def csrf_tag
      %(<input type="hidden" name="authenticity_token" value="#{csrf_token}">)
    end

    def nav_active?(path)
      current = @nav_path || request.path_info
      path == '/' ? current == '/' : current.start_with?(path)
    end

    def apple_nonce
      session[:apple_nonce] ||= SecureRandom.hex(32)
    end

    # Ranks lines by ride count. Returns each segment with pre-computed SVG
    # stroke-dasharray/dashoffset so the view can render a donut without JS.
    def donut_segments(lines, radius: 66)
      ranked = lines.map { |num, data| { line: num, rides: data[:rides] } }
                    .select { |d| d[:rides].positive? }
                    .sort_by { |d| -d[:rides] }
      return [] if ranked.empty?

      segments = ranked.map do |d|
        colors = Ride.color_for(d[:line])
        { line: d[:line], rides: d[:rides], bg: colors[:bg] }
      end

      total = segments.sum { |s| s[:rides] }
      circumference = 2 * Math::PI * radius
      offset = 0

      segments.each do |seg|
        length = (seg[:rides].to_f / total) * circumference
        seg[:percent]  = ((seg[:rides].to_f / total) * 1000).round / 10.0
        seg[:dasharray]  = "#{length} #{circumference - length}"
        seg[:dashoffset] = -offset
        offset += length
      end

      segments
    end

    # Evenly-spaced gridline values (0..max) for the activity bar chart.
    def activity_gridlines(monthly)
      max = monthly.map { |m| m[:rides] }.max.to_i
      return [0] if max.zero?

      [0, (max / 3.0).round, (max * 2 / 3.0).round, max].uniq
    end

    def tram_params
      params.slice('number', 'name', 'description', 'model_id')
    end

    def model_params
      params.slice('name', 'description')
    end

    def ride_params
      params.slice('tram_id', 'line', 'ridden_on')
    end

    def load_home_data(user_id)
      @models          = Model.includes(:trams).order(:name)
      @streak = current_user.current_streak
      @total_trams     = Tram.count
      @ride_count      = Ride.where(user_id: user_id).count
      @ridden_tram_ids = Ride.where(user_id: user_id).distinct.pluck(:tram_id).to_set
      @ridden_lines    = Ride.where(user_id: user_id).distinct.pluck(:line).to_set
      week_start       = Ride.today - ((Ride.today.wday - 1) % 7)
      @week_ride_count = Ride.where(user_id: user_id).where('ridden_on >= ?', week_start).count
      @recent_rides    = Ride.where(user_id: user_id)
                             .includes(tram: :model)
                             .order(ridden_on: :desc, created_at: :desc)
                             .limit(10)
    end
  end

  if APP_ENV == 'development'
    get '/dev/components' do
      erb :'dev/components', layout: :layout_v2
    end
  end

  # ---------------------------------------------------------------
  # Shared before filter
  # ---------------------------------------------------------------
  before do
    @models = Model.includes(:trams).order(:name) if logged_in?
  end

  # ---------------------------------------------------------------
  # Dashboard
  # ---------------------------------------------------------------
  get '/' do
    return erb :landing, layout: :layout_landing_v2 unless logged_in?

    load_home_data(current_user.id)
    erb :index, layout: :layout_v2
  end

  # ---------------------------------------------------------------
  # Statistics
  # ---------------------------------------------------------------
  get '/statistics' do
    require_login
    @stats = current_user.detailed_stats
    erb :'statistics/show'
  end

  # ---------------------------------------------------------------
  # Rides
  # ---------------------------------------------------------------
  get '/rides' do
    require_login

    @models = Model.order(:name)
    @selected_lines = Array(params[:lines]).map(&:to_i).select { |line| Ride::LINES.include?(line) }
    @selected_model_ids = Array(params[:model_ids]).map(&:to_i)
    @from = params[:from]
    @to = params[:to]
    @filters_active = @selected_lines.any? || @selected_model_ids.any? || @from.present? || @to.present?

    scope = Ride.where(user_id: current_user.id)
    scope = scope.where(line: @selected_lines) if @selected_lines.any?
    scope = scope.joins(:tram).where(trams: { model_id: @selected_model_ids }) if @selected_model_ids.any?
    scope = scope.where('ridden_on >= ?', @from) if @from.present?
    scope = scope.where('ridden_on <= ?', @to) if @to.present?

    per_page = 20
    @total_count = scope.count
    @total_pages = [(@total_count / per_page.to_f).ceil, 1].max
    @page = [params[:page].to_i, 1].max
    @page = @total_pages if @page > @total_pages

    @rides = scope.includes(tram: :model)
                  .order(ridden_on: :desc, id: :desc)
                  .offset((@page - 1) * per_page)
                  .limit(per_page)

    erb :'rides/index'
  end

  # ---------------------------------------------------------------
  # Trams
  # ---------------------------------------------------------------
  namespace '/admin' do

    before '/*' do
      require_login
      redirect '/' unless current_user.is_admin
    end

    get '/trams' do
      @models = Model.ordered
      @selected_model_ids = if params['filtered']
                              Array(params['model_ids']).map(&:to_i)
                            else
                              @models.map(&:id)
                            end
      @trams_by_model = Tram.where(model_id: @selected_model_ids)
                            .includes(:model)
                            .order(:number)
                            .group_by(&:model)
      erb :'admin/trams/index'
    end

    get '/trams/new' do
      @tram   = Tram.new
      @models = Model.ordered
      erb :'admin/trams/new'
    end

    post '/trams' do
      @tram = Tram.new(tram_params)
      if @tram.save
        redirect '/admin/trams'
      else
        @models = Model.ordered
        erb :'admin/trams/new'
      end
    end

    get '/trams/:id/edit' do
      @tram   = Tram.find(params['id'])
      @models = Model.ordered
      erb :'admin/trams/edit'
    end

    put '/trams/:id' do
      @tram = Tram.find(params['id'])
      if @tram.update(tram_params)
        redirect '/admin/trams'
      else
        @models = Model.ordered
        erb :'admin/trams/edit'
      end
    end

    delete '/trams/:id' do
      Tram.find(params['id']).destroy
      redirect '/admin/trams'
    end

    get '/users' do
      @users = User.ordered
      ride_counts = Ride.group(:user_id).count
      tram_counts = Ride.group(:user_id).distinct.count(:tram_id)
      line_counts = Ride.group(:user_id).distinct.count(:line)

      @stats_by_user = @users.each_with_object({}) do |user, hash|
        hash[user.id] = {
          rides: ride_counts.fetch(user.id, 0),
          trams: tram_counts.fetch(user.id, 0),
          lines: line_counts.fetch(user.id, 0)
        }
      end

      erb :'admin/users/index'
    end

    # ---------------------------------------------------------------
    # Models
    # ---------------------------------------------------------------
    get '/models/new' do
      @model = Model.new
      erb :'admin/models/new'
    end

    post '/models' do
      @model = Model.new(model_params)
      if @model.save
        redirect '/admin/trams'
      else
        erb :'admin/models/new'
      end
    end



  end

  # ---------------------------------------------------------------
  # Trams (public)
  # ---------------------------------------------------------------
  get '/trams' do
    require_login
    @total_trams     = Tram.count
    @ride_counts     = Ride.where(user_id: current_user.id).group(:tram_id).count
    @ridden_tram_ids = @ride_counts.keys.to_set
    @lines_by_tram   = Tram.lines_by_frequency(Tram.select(:id)).transform_values { |lines| lines.first(3) }
    erb :'trams/index', layout: :layout_v2
  end

  get '/trams/:id' do
    require_login
    @tram       = Tram.includes(:model).find(params['id'])
    @my_rides   = Ride.where(user_id: current_user.id, tram_id: @tram.id)
                      .order(ridden_on: :desc)
    @seen_lines = Ride.where(tram_id: @tram.id).distinct.pluck(:line).sort
    erb :'trams/show'
  end

    # ---------------------------------------------------------------
  # Users
  # ---------------------------------------------------------------

  get '/login' do
    erb :'auth/login', layout: false
  end

  post '/login' do
    user = User.find_by(email: params[:email]&.downcase)
    if user&.authenticate(params['password'])
      session[:user_id] = user.id
      redirect '/'
    end

    @error = 'Fel e-post eller lösenord'
    erb :'auth/login', layout: false
  end

  post '/auth/google' do
    id_token = JSON.parse(request.body.read)['id_token']

    begin
      user = User.from_google_id_token(id_token)
    rescue Google::Auth::IDTokens::VerificationError
      halt 401, 'Ogiltig Google-inloggning'
    rescue User::GoogleEmailNotVerifiedError
      halt 401, 'E-postadressen är inte verifierad hos Google'
    end

    session[:user_id] = user.id
    redirect '/'
  end

  post '/auth/apple' do
    data = JSON.parse(request.body.read)

    begin
      user = User.from_apple_id_token(
        data['id_token'],
        session.delete(:apple_nonce),
        name: data['name'],
        authorization_code: data['code'],
        redirect_uri: "#{request.base_url}/auth/apple"
      )
    rescue User::AppleVerificationError
      halt 401, 'Ogiltig Apple-inloggning'
    rescue User::AppleEmailMissingError
      halt 401, 'E-postadressen är inte verifierad hos Apple'
    end

    session[:user_id] = user.id
    redirect '/'
  end

  delete '/logout' do
    session.clear
    redirect '/login'
  end
  
  # ---------------------------------------------------------------
  # Profile
  # ---------------------------------------------------------------
  get '/profile' do
    require_login
    erb :'profile/show'
  end

  get '/about' do
    erb :'about/index', layout: (logged_in? ? :layout : :layout_landing)
  end

  get '/privacy' do
    erb :privacy, layout: (logged_in? ? :layout : :layout_landing)
  end

  get '/terms' do
    erb :terms, layout: (logged_in? ? :layout : :layout_landing)
  end

  patch '/profile/password' do
    require_login
    user = current_user
    unless user.authenticate(params['current_password'])
      @password_error = 'Nuvarande lösenord stämmer inte'
      return erb :'profile/show'
    end
    if params['new_password'] != params['new_password_confirmation']
      @password_error = 'De nya lösenorden matchar inte'
      return erb :'profile/show'
    end
    if user.update(password: params['new_password'], password_confirmation: params['new_password_confirmation'], password_set: true)
      user.api_tokens.destroy_all
      @password_success = 'Lösenordet har uppdaterats'
    else
      @password_error = user.errors.full_messages.first
    end
    erb :'profile/show'
  end

  post '/profile/link_google' do
    require_login
    id_token = JSON.parse(request.body.read)['id_token']

    begin
      payload = User.verify_google_id_token(id_token)
    rescue Google::Auth::IDTokens::VerificationError
      halt 401, 'Ogiltig Google-inloggning'
    end
    halt 401, 'E-postadressen är inte verifierad hos Google' unless payload['email_verified']
    halt 409, 'Det Google-kontot är redan länkat till ett annat Trams-konto' if User.where(google_uid: payload['sub']).where.not(id: current_user.id).exists?

    current_user.update!(google_uid: payload['sub'])
    redirect '/profile'
  end

  delete '/profile' do
    require_login
    user = current_user
    if user.password_set? && !user.authenticate(params['password'])
      @delete_error = 'Fel lösenord'
      return erb :'profile/show'
    end
    user.destroy
    session.clear
    redirect '/login'
  end

  # ---------------------------------------------------------------
  # Rides
  # ---------------------------------------------------------------
  post '/rides' do
    require_login
    @ride = current_user.rides.new(ride_params)
    @ride.ridden_at = Time.now if @ride.ridden_on == Ride.today
    if @ride.save
      session[:complete_ride_id] = @ride.id
      redirect "/rides/#{@ride.id}/complete"
    else
      load_home_data(current_user.id)
      @nav_path = '/' # this is the home page, although the URL is /rides
      erb :index, layout: :layout_v2
    end
  end

  get '/rides/:id/complete' do
    require_login
    redirect '/' unless session.delete(:complete_ride_id) == params['id'].to_i
    @ride            = Ride.includes(tram: :model).find(params['id'])
    user_id          = current_user.id
    @ride_count      = Ride.where(user_id: user_id).count
    @ridden_tram_count = Ride.where(user_id: user_id).distinct.pluck(:tram_id).size
    @total_trams     = Tram.count
    @ridden_lines_count = Ride.where(user_id: user_id).distinct.pluck(:line).size
    @times_on_tram = Ride.where(user_id: user_id, tram_id: @ride.tram_id).count
    @streak = current_user.current_streak
    @common_lines = @ride.tram.lines_seen_on.first(3)
    erb :'rides/logged', layout: :layout_v2
  end

  delete '/rides/:id' do
    require_login
    ride = Ride.find(params['id'])
    halt 403 if ride.user_id != current_user.id && !current_user.is_admin
    tram_id = ride.tram_id
    ride.destroy

    redirect_to = params['redirect_to']
    if redirect_to && redirect_to.start_with?('/') && !redirect_to.start_with?('//')
      status 302
      headers['Location'] = redirect_to
      halt
    else
      redirect "/trams/#{tram_id}"
    end
  end
end
