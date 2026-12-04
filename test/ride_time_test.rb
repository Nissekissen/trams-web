require_relative 'test_helper'
require_relative '../api'

class RideTimeTest < Minitest::Test
  include Rack::Test::Methods

  def app
    TramsApi
  end

  def setup
    super
    @tram = Tram.create!(number: '101', model: Model.create!(name: 'M32'))
    @user = User.create!(name: 'Anna', email: 'anna@example.com', password: 'secret123')
    @token = @user.generate_token
  end

  def headers
    { 'HTTP_AUTHORIZATION' => "Bearer #{@token}" }
  end

  def log_ride(ridden_on: '2025-12-04', **extra)
    body = { tramId: @tram.id, lineNumber: 3, riddenOn: ridden_on }.merge(extra)
    post '/rides', body.to_json, headers.merge('CONTENT_TYPE' => 'application/json')
  end

  def response_body
    JSON.parse(last_response.body)
  end

  def assert_rejected(code)
    assert_equal 422, last_response.status, last_response.body
    assert_equal code, response_body['code']
    assert_equal 0, Ride.count
  end

  def test_stores_the_time_and_returns_it_in_utc_without_fractions
    log_ride(riddenAt: '2025-12-04T17:42:30.500+01:00')

    assert_equal 200, last_response.status, last_response.body
    assert_equal '2025-12-04T16:42:30Z', response_body['ride']['riddenAt']
  end

  def test_time_is_optional
    log_ride

    assert_equal 200, last_response.status
    assert_nil response_body['ride']['riddenAt']
  end

  def test_compares_the_day_in_swedish_time
    # 23:30 UTC on the 4th is 00:30 on the 5th in Sweden
    log_ride(ridden_on: '2025-12-05', riddenAt: '2025-12-04T23:30:00Z')

    assert_equal 200, last_response.status, last_response.body
  end

  def test_rejects_a_time_on_another_day
    log_ride(riddenAt: '2025-12-02T12:00:00+01:00')

    assert_rejected 'validation_failed'
  end

  def test_rejects_malformed_times_and_times_without_an_offset
    ['', 'abc', '17:42', '2025-12-04T17:42:00', '2026-13-40T17:42:00Z', 1_796_402_520].each do |value|
      log_ride(riddenAt: value)

      assert_rejected 'invalid_ridden_at'
    end
  end

  def test_lists_rides_newest_first_with_untimed_rides_last_within_a_day
    day = Date.new(2025, 12, 4)
    create = ->(attributes) { Ride.create!({ user: @user, tram: @tram, line: 1, ridden_on: day }.merge(attributes)) }
    untimed = create.call({})
    morning = create.call(ridden_at: Time.utc(2025, 12, 4, 7))
    evening = create.call(ridden_at: Time.utc(2025, 12, 4, 17))
    yesterday = create.call(ridden_on: day - 1, ridden_at: Time.utc(2025, 12, 3, 20))

    get '/me/rides', {}, headers

    assert_equal [evening, morning, untimed, yesterday].map(&:id), response_body.map { |ride| ride['id'] }
  end
end
