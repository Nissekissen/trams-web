require_relative 'test_helper'
require_relative '../api'

class TramLinesTest < Minitest::Test
  include Rack::Test::Methods

  def app
    TramsApi
  end

  def setup
    super
    @model = Model.create!(name: 'M32')
    @tram = Tram.create!(number: '101', model: @model)
    @anna = User.create!(name: 'Anna', email: 'anna@example.com', password: 'secret123')
    @bo = User.create!(name: 'Bo', email: 'bo@example.com', password: 'secret123')
    @token = @anna.generate_token
  end

  def ride(line, user: @anna, tram: @tram)
    Ride.create!(user: user, tram: tram, line: line, ridden_on: Date.today)
  end

  def get_json(path)
    get path, {}, 'HTTP_AUTHORIZATION' => "Bearer #{@token}"
    assert_equal 200, last_response.status
    JSON.parse(last_response.body)
  end

  def count_queries
    count = 0
    counter = ->(*, payload) { count += 1 unless %w[SCHEMA TRANSACTION].include?(payload[:name]) }
    ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') { yield }
    count
  end

  def test_orders_lines_by_frequency_across_all_users_then_by_number
    ride(3)
    ride(10)
    ride(10, user: @bo)
    ride(6, user: @bo)

    assert_equal [10, 3, 6], get_json('/trams').first['linesSeenOn']
    assert_equal [10, 3, 6], @tram.lines_seen_on
  end

  def test_a_tram_without_rides_has_no_lines
    tram = get_json('/trams').first
    assert_equal [], tram['linesSeenOn']
    assert_equal [], tram['lineCounts']
  end

  def test_line_counts_add_up_across_users_in_the_same_order_as_lines_seen_on
    ride(3)
    ride(10)
    ride(10, user: @bo)
    ride(6, user: @bo)

    tram = get_json('/trams').first
    assert_equal [{ 'line' => 10, 'rides' => 2 }, { 'line' => 3, 'rides' => 1 }, { 'line' => 6, 'rides' => 1 }],
                 tram['lineCounts']
    assert_equal tram['linesSeenOn'], tram['lineCounts'].map { |c| c['line'] }
  end

  def test_line_counts_only_expose_totals_not_who_rode
    ride(3, user: @bo)

    assert_equal [{ 'line' => 3, 'rides' => 1 }], get_json('/trams').first['lineCounts']
  end

  def test_query_count_does_not_grow_with_the_number_of_trams
    ride(1)
    before = %w[/trams /me/rides].map { |path| count_queries { get_json(path) } }

    5.times do |i|
      ride(2, tram: Tram.create!(number: "20#{i}", model: Model.create!(name: "M#{i}")))
    end
    after = %w[/trams /me/rides].map { |path| count_queries { get_json(path) } }

    assert_equal before, after
  end
end
