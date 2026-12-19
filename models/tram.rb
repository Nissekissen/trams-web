class Tram < ActiveRecord::Base
  belongs_to :model
  has_many :rides, dependent: :destroy

  validates :number, presence: true, uniqueness: { message: "finns redan" }

  def self.ordered
    order(:number)
  end

  # { tram_id => [[line, rides], ...] } across all users' rides, most frequent line
  # first (ties by line number). Only totals, never who rode. One query however many
  # trams are asked for.
  def self.line_counts_by_tram(tram_ids)
    Ride.where(tram_id: tram_ids)
        .group(:tram_id, :line)
        .count
        .sort_by { |(_, line), rides_count| [-rides_count, line] }
        .group_by { |(tram_id, _), _| tram_id }
        .transform_values { |rows| rows.map { |(_, line), rides_count| [line, rides_count] } }
  end

  # { tram_id => [lines] }, same order as line_counts_by_tram.
  def self.lines_by_frequency(tram_ids)
    line_counts_by_tram(tram_ids).transform_values { |counts| counts.map(&:first) }
  end

  def line_counts
    self.class.line_counts_by_tram(id).fetch(id, [])
  end

  def lines_seen_on
    line_counts.map(&:first)
  end

  # Pass `line_counts` when serializing many trams, to avoid a query per tram.
  def to_api_hash(line_counts = self.line_counts)
    {
      id: id,
      number: number,
      name: name.presence,
      description: description.presence,
      model: model.to_api_hash,
      linesSeenOn: line_counts.map(&:first),
      lineCounts: line_counts.map { |line, rides| { line: line, rides: rides } },
    }
  end
end
