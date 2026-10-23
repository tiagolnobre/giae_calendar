# frozen_string_literal: true

module Api
  class BaseController < ApplicationController
    # The API reuses the same session/cookie auth as the HTML views, but
    # unauthenticated requests get a JSON 401 instead of a redirect.
    skip_before_action :authenticate_user!
    before_action :authenticate_api_user!

    # Bearer-token API: sem cookies de sessão válidos para navegadores, o CSRF
    # só bloquearia o POST /api/token de clientes (kiosk/painéis) — nada a proteger.
    skip_forgery_protection

    rescue_from ActiveRecord::RecordNotFound do
      render json: { error: "Not found" }, status: :not_found
    end

    private

    def authenticate_api_user!
      # A valid bearer token takes precedence; otherwise fall back to the
      # session/cookie auth used by the HTML views.
      if (token_user = user_from_api_token)
        @current_user = token_user
      end

      render json: { error: "Not authenticated" }, status: :unauthorized unless user_signed_in?
    end

    def user_from_api_token
      token = bearer_token
      User.authenticate_api_token(token) if token
    end

    def bearer_token
      header = request.headers["Authorization"].to_s
      if (match = /\Abearer\s+(.+)\z/i.match(header))
        match[1]
      end
    end

    # Any date within the target week; falls back to today.
    def requested_date
      Date.parse(params[:date].to_s)
    rescue ArgumentError
      Date.today
    end

    def child_payload(child)
      { id: child.id, name: child.display_name }
    end
  end
end
