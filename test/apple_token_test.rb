require_relative 'test_helper'
require 'minitest/mock'
require 'openssl'

class AppleTokenTest < Minitest::Test
  KEY = OpenSSL::PKey::RSA.new(2048)
  JWK = JWT::JWK.new(KEY, kid: 'test-key')

  def token(key: KEY, **overrides)
    payload = {
      iss: 'https://appleid.apple.com', aud: ENV.fetch('APPLE_BUNDLE_ID'),
      sub: 'apple-123', exp: Time.now.to_i + 600,
      nonce: Digest::SHA256.hexdigest('raw-nonce')
    }.merge(overrides)
    JWT.encode(payload, key, 'RS256', kid: 'test-key')
  end

  def verify(id_token, nonce = 'raw-nonce')
    jwks = { 'keys' => [JWK.export.transform_keys(&:to_s)] }
    User.stub(:apple_jwks, ->(**) { jwks }) { User.verify_apple_id_token(id_token, nonce) }
  end

  def assert_rejected(*args)
    assert_raises(User::AppleVerificationError) { verify(*args) }
  end

  def test_accepts_a_token_for_the_ios_app
    assert_equal 'apple-123', verify(token)['sub']
  end

  def test_accepts_a_token_for_the_web_service
    assert_equal 'apple-123', verify(token(aud: ENV.fetch('APPLE_SERVICE_ID')))['sub']
  end

  def test_rejects_bad_tokens
    assert_rejected token(aud: 'com.someone.else')
    assert_rejected token(iss: 'https://evil.example')
    assert_rejected token(exp: Time.now.to_i - 60)
    assert_rejected token(key: OpenSSL::PKey::RSA.new(2048))
    assert_rejected token, 'other-nonce'
    assert_rejected 'garbage'
  end
end
