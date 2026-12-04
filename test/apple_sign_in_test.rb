require_relative 'test_helper'
require_relative '../api'
require 'minitest/mock'

class AppleSignInTest < Minitest::Test
  include Rack::Test::Methods

  def app
    TramsApi
  end

  def payload(overrides = {})
    { 'sub' => 'apple-123', 'email' => 'anna@example.com', 'email_verified' => 'true' }.merge(overrides)
  end

  def with_payload(data, &block)
    User.stub(:verify_apple_id_token, ->(*) { data }, &block)
  end

  def sign_in(data = payload, **options)
    with_payload(data) { User.from_apple_id_token('fake', 'nonce', **options) }
  end

  def post_apple(body = { id_token: 'fake', nonce: 'nonce' })
    post '/auth/apple', body.to_json, 'CONTENT_TYPE' => 'application/json'
  end

  def existing_user(attributes = {})
    User.create!({ name: 'Anna', email: 'anna@example.com', password: 'secret123' }.merge(attributes))
  end

  # --- User.from_apple_id_token ----------------------------------------------

  def test_creates_a_new_user
    user = sign_in(payload('email' => 'Anna@Example.com'), name: 'Anna A')

    assert_equal 'anna@example.com', user.email
    assert_equal 'Anna A', user.name
    assert_equal 'apple-123', user.apple_uid
    refute user.password_set
  end

  def test_uses_a_fallback_name_when_none_is_sent
    assert_equal 'guest', sign_in(name: '').name
  end

  def test_finds_a_returning_user_by_apple_uid_without_an_email
    user = existing_user(apple_uid: 'apple-123')

    assert_equal user, sign_in({ 'sub' => 'apple-123' })
  end

  def test_links_an_existing_account_with_the_same_verified_email
    user = existing_user

    assert_equal user, sign_in(payload('email_verified' => true))
    assert_equal 'apple-123', user.reload.apple_uid
  end

  def test_rejects_a_new_user_without_an_email
    assert_raises(User::AppleEmailMissingError) { sign_in({ 'sub' => 'apple-123' }) }
  end

  def test_does_not_link_an_unverified_email
    user = existing_user

    assert_raises(User::AppleEmailMissingError) { sign_in(payload('email_verified' => 'false')) }
    assert_nil user.reload.apple_uid
  end

  # --- POST /auth/apple --------------------------------------------------------

  def test_route_returns_a_working_token_and_the_user
    with_payload(payload) { post_apple }

    assert_equal 200, last_response.status
    body = JSON.parse(last_response.body)
    assert_equal 'anna@example.com', body['user']['email']

    get '/me', {}, 'HTTP_AUTHORIZATION' => "Bearer #{body['token']}"
    assert_equal 200, last_response.status
  end

  def test_route_requires_an_id_token_and_nonce
    post_apple({ id_token: 'fake' })
    assert_equal 400, last_response.status

    post_apple({ nonce: 'nonce' })
    assert_equal 400, last_response.status
  end

  def test_route_rejects_an_invalid_token
    User.stub(:verify_apple_id_token, ->(*) { raise User::AppleVerificationError }) { post_apple }

    assert_equal 401, last_response.status
  end

  def test_route_rejects_a_new_user_without_an_email
    with_payload({ 'sub' => 'apple-123' }) { post_apple }

    assert_equal 401, last_response.status
  end
end
