require_relative 'test_helper'

class CurrentStreakTest < Minitest::Test
  def setup
    super
    model = Model.create!(name: 'M32')
    @tram = Tram.create!(number: '413', model: model)
    @user = User.create!(name: 'Anna', email: 'anna@example.com', password: 'secret123')
    @today = Ride.today
  end

  def ride(days_ago, user: @user)
    Ride.create!(user: user, tram: @tram, line: 3, ridden_on: @today - days_ago)
  end

  def test_no_rides
    assert_equal({ days: 0, active_today: false }, @user.current_streak)
  end

  def test_ride_today_only
    ride 0

    assert_equal({ days: 1, active_today: true }, @user.current_streak)
  end

  def test_streak_ending_today
    [0, 1, 2].each { |days_ago| ride days_ago }

    assert_equal({ days: 3, active_today: true }, @user.current_streak)
  end

  def test_streak_ending_yesterday_is_still_alive
    [1, 2].each { |days_ago| ride days_ago }

    assert_equal({ days: 2, active_today: false }, @user.current_streak)
  end

  def test_streak_is_broken_after_a_missed_day
    [2, 3, 4].each { |days_ago| ride days_ago }

    assert_equal({ days: 0, active_today: false }, @user.current_streak)
  end

  def test_gap_ends_the_count
    [0, 1, 3, 4].each { |days_ago| ride days_ago }

    assert_equal({ days: 2, active_today: true }, @user.current_streak)
  end

  def test_several_rides_on_one_day_count_once
    2.times { ride 0 }
    ride 1

    assert_equal({ days: 2, active_today: true }, @user.current_streak)
  end

  def test_other_users_rides_do_not_count
    other = User.create!(name: 'Bo', email: 'bo@example.com', password: 'secret123')
    ride 0, user: other

    assert_equal({ days: 0, active_today: false }, @user.current_streak)
  end
end
