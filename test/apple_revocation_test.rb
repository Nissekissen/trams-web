require_relative 'test_helper'
require 'minitest/mock'

class AppleRevocationTest < Minitest::Test
  def payload
    { 'sub' => 'apple-123', 'aud' => 'com.example.trams', 'email' => 'anna@example.com', 'email_verified' => true }
  end

  def sign_in
    User.stub(:verify_apple_id_token, ->(*) { payload }) do
      User.from_apple_id_token('fake', 'nonce', authorization_code: 'code')
    end
  end

  def test_sign_in_stores_the_refresh_token_and_client_id
    user = AppleAuth.stub(:exchange_code, 'refresh') { sign_in }

    assert_equal 'refresh', user.reload.apple_refresh_token
    assert_equal 'com.example.trams', user.apple_client_id
  end

  def test_sign_in_succeeds_when_the_exchange_fails
    user = nil
    capture_io { AppleAuth.stub(:exchange_code, ->(*) { raise AppleAuth::Error }) { user = sign_in } }

    assert user.persisted?
    assert_nil user.apple_refresh_token
  end

  def test_destroying_a_user_revokes_the_token
    user = AppleAuth.stub(:exchange_code, 'refresh') { sign_in }
    revoked = nil

    AppleAuth.stub(:revoke, ->(*args) { revoked = args }) { user.destroy! }

    assert_equal ['refresh', 'com.example.trams'], revoked
  end

  def test_user_is_deleted_even_if_revocation_fails
    user = AppleAuth.stub(:exchange_code, 'refresh') { sign_in }

    capture_io { AppleAuth.stub(:revoke, ->(*) { raise AppleAuth::Error }) { user.destroy! } }

    refute User.exists?(user.id)
  end
end
