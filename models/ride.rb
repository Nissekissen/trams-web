class Ride < ActiveRecord::Base
  belongs_to :tram
  belongs_to :user

  LINES = (1..12).to_a
  TIME_ZONE = 'Europe/Stockholm'
  # How far ahead ridden_at may be, to allow for a client clock that runs fast
  CLOCK_SKEW = 5 * 60
  validates :line, inclusion: { in: LINES }
  validates :ridden_on, presence: { message: "måste vara ett giltigt datum" }
  validate :ridden_at_falls_on_ridden_on
  validate :ride_is_not_in_the_future

  LINE_COLORS = {
    1  => { bg: '#fefefe', text: '#221e1f' },
    2  => { bg: '#fedc00', text: '#00384d' },
    3  => { bg: '#0079c1', text: '#fefefe' },
    4  => { bg: '#00a05f', text: '#fefefe' },
    5  => { bg: '#ee3c41', text: '#fefefe' },
    6  => { bg: '#f79627', text: '#00384d' },
    7  => { bg: '#9c5606', text: '#fefefe' },
    8  => { bg: '#a54399', text: '#fefefe' },
    9  => { bg: '#b8e2f8', text: '#00384d' },
    10 => { bg: '#c8de8d', text: '#00384d' },
    11 => { bg: '#221e1f', text: '#fefefe' },
    12 => { bg: '#55c1b5', text: '#00384d' }
  }.freeze

  # Today's date in Sweden, whatever time zone the server runs in
  def self.today
    Time.now.in_time_zone(TIME_ZONE).to_date
  end

  def self.ordered
    order(:ridden_on)
  end

  def self.color_for(line)
    LINE_COLORS.fetch(line)
  end

  # Pass `lines_by_tram` (see Tram.lines_by_frequency) when serializing many rides.
  def to_api_hash(lines_by_tram = nil)
    {
      id: id,
      tram: lines_by_tram ? tram.to_api_hash(lines_by_tram.fetch(tram_id, [])) : tram.to_api_hash,
      line: line.to_s,
      riddenOn: ridden_on,
      riddenAt: ridden_at&.utc&.iso8601
    }
  end

  private

  def ride_is_not_in_the_future
    errors.add(:ridden_on, "kan inte vara i framtiden") if ridden_on && ridden_on > self.class.today
    errors.add(:ridden_at, "kan inte vara i framtiden") if ridden_at && ridden_at > Time.now + CLOCK_SKEW
  end

  def ridden_at_falls_on_ridden_on
    return if ridden_at.nil? || ridden_on.nil?
    return if ridden_at.in_time_zone(TIME_ZONE).to_date == ridden_on

    errors.add(:ridden_at, "måste vara samma dag som datumet för resan")
  end
end
