require_relative 'test_helper'
require_relative '../api'

class ApiPasswordTest < Minitest::Test
  include Rack::Test::Methods

  def app
    TramsApi
  end

  def setup
    super
    @user = User.create!(name: 'Anna', email: 'anna@example.com', password: 'secret123')
    @token = @user.generate_token
  end

  def headers
    { 'HTTP_AUTHORIZATION' => "Bearer #{@token}" }
  end

  def change_password(current: 'secret123', new_password: 'newsecret456', confirmation: new_password)
    body = { currentPassword: current, newPassword: new_password, newPasswordConfirmation: confirmation }.compact
    patch '/me/password', body.to_json, headers.merge('CONTENT_TYPE' => 'application/json')
  end

  def assert_rejected(code)
    assert_equal 422, last_response.status
    assert_equal code, JSON.parse(last_response.body)['code']
    assert @user.reload.authenticate('secret123'), 'password should be unchanged'
  end

  def test_me_reports_whether_a_password_is_set
    get '/me', {}, headers
    assert_equal true, JSON.parse(last_response.body)['passwordSet']

    @user.update!(password_set: false)
    get '/me', {}, headers
    assert_equal false, JSON.parse(last_response.body)['passwordSet']
  end

  def test_changes_the_password
    change_password

    assert_equal 200, last_response.status
    assert @user.reload.authenticate('newsecret456')
  end

  def test_sets_a_first_password_without_the_current_one
    @user.update!(password_set: false)

    change_password(current: nil)

    assert_equal 200, last_response.status
    assert_equal true, JSON.parse(last_response.body)['user']['passwordSet']
    assert @user.reload.authenticate('newsecret456')
  end

  def test_rejects_a_wrong_or_missing_current_password
    change_password(current: 'wrong')
    assert_rejected 'wrong_password'

    change_password(current: nil)
    assert_rejected 'wrong_password'
  end

  def test_rejects_an_empty_new_password
    change_password(new_password: '')
    assert_rejected 'missing_password'
  end

  def test_rejects_a_mismatched_or_missing_confirmation
    change_password(confirmation: 'something-else')
    assert_rejected 'password_mismatch'

    change_password(confirmation: nil)
    assert_rejected 'password_mismatch'
  end

  def test_rejects_a_password_that_is_too_long
    change_password(new_password: 'a' * 73)
    assert_rejected 'validation_failed'
  end

  def test_requires_a_token
    patch '/me/password', {}
    assert_equal 401, last_response.status
  end
end
