require_relative 'test_helper'
require 'minitest/mock'

class RideFutureTest < Minitest::Test
  # 23:30 UTC on 4 December is 00:30 on 5 December in Sweden
  NOW = Time.utc(2025, 12, 4, 23, 30)

  def setup
    super
    @tram = Tram.create!(number: '101', model: Model.create!(name: 'M32'))
    @user = User.create!(name: 'Anna', email: 'anna@example.com', password: 'secret123')
  end

  def errors_for(**attributes)
    Time.stub(:now, NOW) do
      ride = Ride.new({ user: @user, tram: @tram, line: 1, ridden_on: Date.new(2025, 12, 5) }.merge(attributes))
      ride.valid?
      ride.errors.attribute_names
    end
  end

  def test_accepts_today_in_swedish_time
    assert_empty errors_for
  end

  def test_rejects_a_date_after_today
    assert_equal [:ridden_on], errors_for(ridden_on: Date.new(2025, 12, 6))
  end

  def test_allows_a_slightly_fast_client_clock
    assert_empty errors_for(ridden_at: NOW + 4 * 60)
  end

  def test_rejects_a_time_further_ahead
    assert_equal [:ridden_at], errors_for(ridden_at: NOW + 6 * 60)
  end
end
