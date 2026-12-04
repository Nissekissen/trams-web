require 'active_support/cache'

class Rack::Attack
  # Sinatra has no Rails.cache for rack-attack to auto-detect, so the
  # store has to be set explicitly. In-memory is fine here since Puma
  # runs as a single process (no `workers` configured).
  self.cache.store = ActiveSupport::Cache::MemoryStore.new

  # Throttling is real request-rate protection, not app logic under test —
  # without this, the test suite trips the login throttle after a handful
  # of auth tests and every later test in the run gets a false 403.
  self.enabled = false if APP_ENV == 'test'

  AUTH_PATHS = ['/login', '/api/auth/login'].freeze
  GOOGLE_AUTH_PATHS = ['/auth/google', '/api/auth/google'].freeze
  APPLE_AUTH_PATHS = ['/auth/apple', '/api/auth/apple'].freeze

  throttle('logins/ip', limit: 5, period: 60) do |req|
    req.ip if req.post? && AUTH_PATHS.include?(req.path)
  end

  throttle('google-auth/ip', limit: 10, period: 60) do |req|
    req.ip if req.post? && GOOGLE_AUTH_PATHS.include?(req.path)
  end

  throttle('apple-auth/ip', limit: 10, period: 60) do |req|
    req.ip if req.post? && APPLE_AUTH_PATHS.include?(req.path)
  end

  # Per token rather than IP, since many phones can share one mobile network address
  throttle('api-rides/token', limit: 30, period: 60) do |req|
    req.get_header('HTTP_AUTHORIZATION') if req.post? && req.path == '/api/rides'
  end

  # Both accept a current password, so guessing has to be slowed down. The web
  # form is a POST with _method=PATCH, which is not yet rewritten at this point.
  throttle('password-change/ip', limit: 5, period: 60) do |req|
    web = req.post? && req.path == '/profile/password'
    api = req.patch? && req.path == '/api/me/password'
    req.ip if web || api
  end

  # The API's clients expect the same JSON error shape as everywhere else
  self.throttled_responder = lambda do |req|
    if req.path.start_with?('/api/')
      body = { error: 'För många försök, vänta en stund', code: 'rate_limited' }.to_json
      [429, { 'content-type' => 'application/json' }, [body]]
    else
      [429, { 'content-type' => 'text/plain; charset=utf-8' }, ['För många försök, vänta en stund']]
    end
  end
end
