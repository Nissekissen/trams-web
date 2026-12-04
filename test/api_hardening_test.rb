require_relative 'test_helper'
require_relative '../api'
require_relative '../app'
require 'minitest/mock'

class ApiHardeningTest < Minitest::Test
  include Rack::Test::Methods

  def app
    @app || TramsApi
  end

  def setup
    super
    @model = Model.create!(name: 'M32')
    @tram = Tram.create!(number: '101', model: @model)
    @user = User.create!(name: 'Anna', email: 'anna@example.com', password: 'secret123')
    @token = @user.generate_token
  end

  def json_headers(token = @token)
    { 'HTTP_AUTHORIZATION' => "Bearer #{token}", 'CONTENT_TYPE' => 'application/json' }
  end

  def body
    JSON.parse(last_response.body)
  end

  # Rack::Attack is switched off in tests, so it is turned on just for these
  def with_rate_limits
    @app = Rack::Builder.new do
      use Rack::Attack
      map('/api') { run TramsApi }
    end.to_app
    Rack::Attack.cache.store.clear
    Rack::Attack.enabled = true
    yield
  ensure
    Rack::Attack.enabled = false
    Rack::Attack.cache.store.clear
  end

  def test_meta_is_public_and_reports_the_minimum_app_version
    original = ENV['MIN_APP_VERSION']
    ENV['MIN_APP_VERSION'] = '1.2.0'
    get '/meta'
    assert_equal '1.2.0', body['minAppVersion']

    ENV.delete('MIN_APP_VERSION')
    get '/meta'
    assert_equal '0.0.0', body['minAppVersion']
  ensure
    ENV['MIN_APP_VERSION'] = original
  end

  def test_lines_are_integers_in_both_directions
    post '/rides', { tramId: @tram.id, line: 7, riddenOn: Date.new(2025, 12, 4) }.to_json, json_headers
    assert_equal 7, body['ride']['line']

    get '/trams', {}, json_headers
    assert_equal [7], body.first['linesSeenOn']
  end

  def test_tram_numbers_are_unique
    duplicate = Tram.new(number: '101', model: @model)

    refute duplicate.valid?
    assert_raises(ActiveRecord::RecordNotUnique) { duplicate.save!(validate: false) }
  end

  def test_logging_rides_is_rate_limited_per_token
    other_token = @user.generate_token

    with_rate_limits do
      30.times { post '/api/rides', '{}', json_headers }
      refute_equal 429, last_response.status

      post '/api/rides', '{}', json_headers
      assert_equal 429, last_response.status
      assert_equal 'rate_limited', body['code']

      post '/api/rides', '{}', json_headers(other_token)
      refute_equal 429, last_response.status
    end
  end

  def test_password_changes_are_rate_limited
    with_rate_limits do
      6.times { patch '/api/me/password', '{}', json_headers }

      assert_equal 429, last_response.status
    end
  end

  def test_web_google_login_rejects_an_unverified_email
    @app = TramsApp
    header 'Host', 'localhost'

    User.stub(:from_google_id_token, ->(*) { raise User::GoogleEmailNotVerifiedError }) do
      post '/auth/google', { id_token: 'fake' }.to_json, 'CONTENT_TYPE' => 'application/json'
    end

    assert_equal 401, last_response.status
  end

  def test_admin_sees_why_a_duplicate_tram_was_not_saved
    @app = TramsApp
    header 'Host', 'localhost'
    @user.update!(is_admin: true)
    post '/login', email: @user.email, password: 'secret123'

    post '/admin/trams', number: '101', model_id: @model.id

    assert_equal 200, last_response.status
    assert_includes last_response.body, 'finns redan'
  end
end
