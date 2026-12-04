require 'net/http'
require 'json'
require 'openssl'
require 'jwt'

module AppleAuth
  class Error < StandardError; end

  BASE_URL = 'https://appleid.apple.com'

  # trades one-time code with refresh token
  def self.exchange_code(code, client_id, redirect_uri: nil)
    params = { code: code, grant_type: 'authorization_code' }
    params[:redirect_uri] = redirect_uri if redirect_uri
    response = post('/auth/token', client_id, params)
    JSON.parse(response.body).fetch('refresh_token')
  end

  def self.revoke(refresh_token, client_id)
    post('/auth/revoke', client_id, token: refresh_token, token_type_hint: 'refresh_token')
  end

  def self.client_secret(client_id)
    key = OpenSSL::PKey::EC.new(ENV.fetch('APPLE_PRIVATE_KEY').gsub('\n', "\n"))
    now = Time.now.to_i
    claims = { iss: ENV.fetch('APPLE_TEAM_ID'), iat: now, exp: now + 300, aud: BASE_URL, sub: client_id }
    JWT.encode(claims, key, 'ES256', kid: ENV.fetch('APPLE_KEY_ID'))
  end

  def self.post(path, client_id, params)
    form = params.merge(client_id: client_id, client_secret: client_secret(client_id))
    response = Net::HTTP.post_form(URI("#{BASE_URL}#{path}"), form)
    raise Error, "Apple #{path} return #{response.code}: #{response.body}" unless response.is_a?(Net::HTTPSuccess)

    response
  end

  private_class_method :post
end
