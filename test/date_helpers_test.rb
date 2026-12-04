require_relative 'test_helper'

class DateHelpersTest < Minitest::Test
  include DateHelpers

  def test_short_date_uses_swedish_month_names
    assert_equal '7 Nov', short_date(Date.new(2026, 11, 7))
    assert_equal '1 Maj', short_date(Date.new(2026, 5, 1))
    assert_equal '31 Okt', short_date(Date.new(2026, 10, 31))
  end
end
