#!/usr/bin/env bash
# Regenerates the Portuguese holiday fixture from the Ruby `holidays` gem, the
# same source the Rails app uses for `Holidays.on(date, :pt)`.
#
# Run from the repository root after changing the year range:
#   ios/scripts/refresh_holiday_fixture.sh
set -euo pipefail

FIRST_YEAR="${1:-2024}"
LAST_YEAR="${2:-2032}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TARGET="$ROOT/ios/GiaeCalendarKit/Tests/GiaeCalendarKitTests/Fixtures/pt_holidays_${FIRST_YEAR}_${LAST_YEAR}.json"

cd "$ROOT"

FIRST_YEAR="$FIRST_YEAR" LAST_YEAR="$LAST_YEAR" TARGET="$TARGET" bundle exec ruby <<'RUBY'
require "holidays"
require "json"
require "date"

first = ENV.fetch("FIRST_YEAR").to_i
last = ENV.fetch("LAST_YEAR").to_i

# Keyed by year, each value the ISO dates `Holidays.on(date, :pt)` returns
# anything for. The Swift tests compare day by day.
result = {}
(first..last).each do |year|
  dates = []
  date = Date.new(year, 1, 1)
  year_end = Date.new(year, 12, 31)
  while date <= year_end
    dates << date.to_s unless Holidays.on(date, :pt).empty?
    date += 1
  end
  result[year] = dates
end

File.write(ENV.fetch("TARGET"), JSON.pretty_generate(result))
total = result.values.sum(&:size)
puts "Wrote #{result.size} years / #{total} holiday days to #{ENV.fetch("TARGET")}"
RUBY
