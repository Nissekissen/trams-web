class Tram < ActiveRecord::Base
  belongs_to :model
  has_many :rides, dependent: :destroy

  validates :number, presence: true, uniqueness: { message: "finns redan" }

  def self.ordered
    order(:number)
  end

  # { tram_id => [lines] } across all users' rides, most frequent line first
  # (ties by line number). One query however many trams are asked for.
  def self.lines_by_frequency(tram_ids)
    Ride.where(tram_id: tram_ids)
        .group(:tram_id, :line)
        .count
        .sort_by { |(_, line), rides_count| [-rides_count, line] }
        .group_by { |(tram_id, _), _| tram_id }
        .transform_values { |rows| rows.map { |(_, line), _| line } }
  end

  def lines_seen_on
    self.class.lines_by_frequency(id).fetch(id, [])
  end

  # Pass `lines` when serializing many trams, to avoid a query per tram.
  def to_api_hash(lines = lines_seen_on)
    {
      id: id,
      number: number,
      name: name.presence,
      description: description.presence,
      model: model.to_api_hash,
      linesSeenOn: lines,
    }
  end
end
