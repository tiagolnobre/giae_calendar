# frozen_string_literal: true

module Api
  class MealsController < BaseController
    before_action :require_child!

    # GET /api/meals/week?date=YYYY-MM-DD
    # `date` may be any day within the requested week (defaults to today).
    def week
      @child = current_child
      @date = requested_date
      week_start = @date.beginning_of_week(:monday)
      week_end = week_start.end_of_week(:monday)

      details_by_date = @child.meal_details_for_week(@date).group_by(&:date)

      days = (week_start..week_end).map do |date|
        {
          date: date.iso8601,
          weekday: I18n.t("date.day_names")[date.wday],
          is_holiday: Holidays.on(date, :pt).any?,
          meals: details_by_date.fetch(date, []).map { |detail| meal_detail_payload(detail) }
        }
      end

      render json: {
        child: child_payload(@child),
        week_start: week_start.iso8601,
        week_end: week_end.iso8601,
        days: days
      }
    end

    private

    def require_child!
      return if current_child

      render json: { error: "No child selected" }, status: :unprocessable_entity
    end

    def meal_detail_payload(detail)
      {
        period: detail.period,
        soup: detail.soup,
        main_dish: detail.main_dish,
        vegetables: detail.vegetables,
        dessert: detail.dessert,
        bread: detail.bread
      }
    end
  end
end
