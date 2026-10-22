require "test_helper"

module Api
  class TokensControllerTest < ActionDispatch::IntegrationTest
    setup do
      @user = users(:one)
    end

    test "should issue token with valid credentials" do
      post api_token_path, params: { email: @user.email, password: "password123" }

      assert_response :success
      body = JSON.parse(response.body)
      assert match = body["token"]
      assert_equal User::API_TOKEN_PREFIX, match[0, User::API_TOKEN_PREFIX.length]
      assert_equal @user.email, body.dig("user", "email")
      # Only the digest is persisted, never the plaintext token
      assert_not_equal match, @user.reload.api_token_digest
      assert_equal @user.reload, User.authenticate_api_token(match)
    end

    test "should reject invalid credentials" do
      post api_token_path, params: { email: @user.email, password: "wrong" }

      assert_response :unauthorized
      assert_equal({ "error" => "Invalid credentials" }, JSON.parse(response.body))
    end

    test "should reject unknown email" do
      post api_token_path, params: { email: "nobody@example.com", password: "whatever" }

      assert_response :unauthorized
    end

    test "should rotate existing token" do
      old_token = @user.generate_api_token!
      new_token = @user.generate_api_token!

      get api_children_week_status_path, headers: { "Authorization" => "Bearer #{old_token}" }
      assert_response :unauthorized

      get api_children_week_status_path, headers: { "Authorization" => "Bearer #{new_token}" }
      assert_response :success
    end

    test "should authenticate endpoints with bearer token without session" do
      token = @user.generate_api_token!
      @child = children(:one)

      delete sign_out_path
      get api_children_week_status_path, headers: { "Authorization" => "Bearer #{token}" }

      assert_response :success
      body = JSON.parse(response.body)
      assert body["children"].any? { |child| child["id"] == @child.id }
    end

    test "should reject invalid bearer token" do
      delete sign_out_path
      get api_children_week_status_path, headers: { "Authorization" => "Bearer gcae_invalidtoken" }

      assert_response :unauthorized
    end

    test "should revoke token on destroy" do
      token = @user.generate_api_token!
      delete api_token_path, headers: { "Authorization" => "Bearer #{token}" }
      assert_response :no_content

      get api_children_week_status_path, headers: { "Authorization" => "Bearer #{token}" }
      assert_response :unauthorized
    end
  end
end
