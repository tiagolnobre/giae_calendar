require "test_helper"

module Api
  class MealsControllerTest < ActionDispatch::IntegrationTest
    setup do
      @user = users(:one)
      @child = children(:one)
      @child.update!(giae_username: "testuser", giae_password: "testpass")
      post sign_in_path, params: { email: @user.email, password: "password123" }
      follow_redirect!
    end

    test "should return 401 when not authenticated" do
      delete sign_out_path
      get api_meals_week_path
      assert_response :unauthorized
      assert_equal({ "error" => "Not authenticated" }, JSON.parse(response.body))
    end

    test "should return weekly meals for current week by default" do
      monday = Date.today.beginning_of_week(:monday)
      @child.meal_details.create!(
        date: monday,
        period: "Almoço",
        soup: "Sopa de legumes",
        main_dish: "Frango assado"
      )

      get api_meals_week_path
      assert_response :success

      body = JSON.parse(response.body)
      assert_equal @child.id, body.dig("child", "id")
      assert_equal monday.iso8601, body["week_start"]
      assert_equal monday.end_of_week(:monday).iso8601, body["week_end"]

      assert_equal 7, body["days"].size
      monday_day = body["days"].first
      assert_equal monday.iso8601, monday_day["date"]
      assert_equal false, monday_day["is_holiday"]
      assert_equal 1, monday_day["meals"].size
      assert_equal "Almoço", monday_day["meals"].first["period"]
      assert_equal "Frango assado", monday_day["meals"].first["main_dish"]
      assert_equal "Sopa de legumes", monday_day["meals"].first["soup"]
    end

    test "should select week from any date within that week" do
      monday = (2.weeks.ago.to_date).beginning_of_week(:monday)
      friday = monday + 4.days
      @child.meal_details.create!(date: friday, period: "Almoço", main_dish: "Bacalhau à Brás")

      get api_meals_week_path(date: friday.iso8601)
      assert_response :success

      body = JSON.parse(response.body)
      assert_equal monday.iso8601, body["week_start"]
      friday_day = body["days"].find { |day| day["date"] == friday.iso8601 }
      assert_equal "Bacalhau à Brás", friday_day["meals"].first["main_dish"]
    end

    test "should return empty meals for days without menu" do
      get api_meals_week_path
      assert_response :success

      body = JSON.parse(response.body)
      assert body["days"].all? { |day| day["meals"] == [] }
    end

    test "should return 422 when user has no children" do
      @user.children.destroy_all
      get api_meals_week_path
      assert_response :unprocessable_entity
      assert_equal({ "error" => "No child selected" }, JSON.parse(response.body))
    end
  end
end
