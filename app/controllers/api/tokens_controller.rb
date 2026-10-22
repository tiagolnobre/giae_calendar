# frozen_string_literal: true

module Api
  # Issues and revokes API bearer tokens.
  #
  # POST /api/token        { "email": "...", "password": "..." } => { "token": "gcae_..." }
  # DELETE /api/token      (with Bearer token or signed-in session) revokes the token
  class TokensController < BaseController
    skip_before_action :authenticate_api_user!, only: :create

    def create
      user = User.find_by(email: params[:email])

      return render json: { error: "Invalid credentials" }, status: :unauthorized unless user&.authenticate(params[:password])

      token = user.generate_api_token!
      render json: {
        token: token,
        token_type: "Bearer",
        user: { id: user.id, email: user.email }
      }
    end

    def destroy
      current_user.clear_api_token!
      head :no_content
    end
  end
end
