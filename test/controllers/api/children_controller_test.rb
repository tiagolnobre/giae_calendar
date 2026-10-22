require "test_helper"

module Api
  class ChildrenControllerTest < ActionDispatch::IntegrationTest
    setup do
      @user = users(:one)
      @child = children(:one)
      @child.update!(giae_username: "testuser", giae_password: "testpass")
      @other_child = Child.create!(user: @user, giae_username: "otheruser")
      post sign_in_path, params: { email: @user.email, password: "password123" }
      follow_redirect!
    end

    test "should return 401 when not authenticated" do
      delete sign_out_path
      get api_children_week_status_path
      assert_response :unauthorized
      assert_equal({ "error" => "Not authenticated" }, JSON.parse(response.body))
    end

    test "should return bought and not bought tickets for each child" do
      monday = Date.today.beginning_of_week(:monday)
      @child.meal_tickets.create!(date: monday, bought: true, dish_type: "meat")
      @child.meal_tickets.create!(date: monday + 1.day, bought: false)
      @other_child.meal_tickets.create!(date: monday, bought: true, dish_type: "fish")

      get api_children_week_status_path
      assert_response :success

      body = JSON.parse(response.body)
      assert_equal monday.iso8601, body["week_start"]
      assert_equal monday.end_of_week(:monday).iso8601, body["week_end"]
      assert_equal 2, body["children"].size

      first = body["children"].find { |child| child["id"] == @child.id }
      assert_equal "Maria Nobre", first["name"]
      assert_equal 1, first["bought_count"]
      assert_equal 1, first["not_bought_count"]
      assert_equal 2, first["days"].size
      monday_entry = first["days"].find { |day| day["date"] == monday.iso8601 }
      assert_equal true, monday_entry["bought"]
      assert_equal "meat", monday_entry["dish_type"]

      second = body["children"].find { |child| child["id"] == @other_child.id }
      assert_equal 1, second["bought_count"]
      assert_equal 0, second["not_bought_count"]
      assert_equal "fish", second["days"].first["dish_type"]
    end

    test "should return children without tickets for the week" do
      get api_children_week_status_path
      assert_response :success

      body = JSON.parse(response.body)
      assert_equal 2, body["children"].size
      assert body["children"].all? { |child| child["days"] == [] && child["bought_count"] == 0 }
    end

    test "should select week from past date" do
      monday = (3.weeks.ago.to_date).beginning_of_week(:monday)
      @child.meal_tickets.create!(date: monday, bought: true)

      get api_children_week_status_path(date: (monday + 2.days).iso8601)
      assert_response :success

      body = JSON.parse(response.body)
      assert_equal monday.iso8601, body["week_start"]
      first = body["children"].find { |child| child["id"] == @child.id }
      assert_equal 1, first["bought_count"]
    end
  end
end
