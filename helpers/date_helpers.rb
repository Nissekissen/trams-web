module DateHelpers
  # strftime('%b') only gives English month names
  SHORT_MONTHS = %w[Jan Feb Mar Apr Maj Jun Jul Aug Sep Okt Nov Dec].freeze

  # 7 Nov
  def short_date(date)
    "#{date.day} #{SHORT_MONTHS[date.month - 1]}"
  end
end
