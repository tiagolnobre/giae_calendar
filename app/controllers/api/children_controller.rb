# frozen_string_literal: true

module Api
  class ChildrenController < BaseController
    # GET /api/children/week_status?date=YYYY-MM-DD
    # `date` may be any day within the requested week (defaults to today).
    # Returns every child of the current user with bought / not-bought
    # meal tickets for that week.
    def week_status
      @date = requested_date
      week_start = @date.beginning_of_week(:monday)
      week_end = week_start.end_of_week(:monday)

      children_payload = current_user.children.order(:id).map do |child|
        tickets_by_date = child.meal_tickets_for_week(@date).index_by(&:date)

        days = (week_start..week_end).filter_map do |date|
          ticket = tickets_by_date[date]
          next unless ticket

          { date: date.iso8601, bought: ticket.bought, dish_type: ticket.dish_type }
        end

        bought_count = days.count { |day| day[:bought] }

        {
          id: child.id,
          name: child.display_name,
          balance_cents: child.latest_saldo&.cents,
          days: days,
          bought_count: bought_count,
          not_bought_count: days.size - bought_count
        }
      end

      render json: {
        week_start: week_start.iso8601,
        week_end: week_end.iso8601,
        children: children_payload
      }
    end
  end
end
