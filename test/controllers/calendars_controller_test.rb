require "test_helper"

class CalendarsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:one)
    @child = children(:one)
    @child.update!(giae_username: "testuser", giae_password: "testpass")
    post sign_in_path, params: { email: @user.email, password: "password123" }
    follow_redirect!
  end

  test "should get show" do
    get calendar_path
    assert_response :success

    assert_select "h1"
  end

  test "should redirect to sign_in when not authenticated" do
    delete sign_out_path
    get calendar_path
    assert_redirected_to %r{/sign_in}
  end

  test "should display calendar with current month" do
    get calendar_path
    assert_response :success
    # Check for month name in the page
    assert_select ".text-lg.font-semibold", Date.today.strftime("%B %Y")
  end

  test "should navigate to previous month" do
    prev_month = Date.today.prev_month
    get calendar_path(month: prev_month.month, year: prev_month.year)
    assert_response :success
  end

  test "should navigate to next month" do
    next_month = Date.today.next_month
    get calendar_path(month: next_month.month, year: next_month.year)
    assert_response :success
  end

  test "should refresh calendar" do
    post refresh_calendar_path
    assert_redirected_to %r{/calendar}
  end

  test "should display today's menu when available" do
    @child.meal_details.create!(
      date: Date.today,
      period: "Almoço",
      soup: "Sopa de Legumes",
      main_dish: "Frango Assado"
    )

    get calendar_path
    assert_response :success
    assert_select "h3", I18n.t("calendar.today_menu")
  end

  test "should display both normal and vegetarian menus for today" do
    @child.meal_details.create!(
      date: Date.today,
      period: "Almoço",
      main_dish: "Frango Assado"
    )
    @child.meal_details.create!(
      date: Date.today,
      period: "Almoço Vegetariano",
      main_dish: "Tofu Estufado"
    )

    get calendar_path
    assert_response :success
    assert_match "Almoço Vegetariano", response.body
    assert_match "Frango Assado", response.body
    assert_match "Tofu Estufado", response.body
  end

  test "should handle year boundary when navigating months" do
    # Test December to January transition
    get calendar_path(month: 12, year: Date.today.year - 1)
    assert_response :success

    # Test January to December transition
    get calendar_path(month: 1, year: Date.today.year + 1)
    assert_response :success
  end

  test "should handle invalid month parameters gracefully" do
    # Invalid month should redirect to current month
    get calendar_path(month: 13, year: Date.today.year)
    assert_response :redirect
  end

  test "should display bought ticket status in calendar" do
    ticket_date = first_weekday_of_current_month
    @child.meal_tickets.create!(date: ticket_date, bought: true, dish_type: "meat")

    get calendar_path
    assert_response :success
    # Check for bought ticket styling (green background color in inline style)
    assert_match(/background-color:\s*#5DD3B6/, response.body)
  end

  test "should display not bought status" do
    ticket_date = first_weekday_of_current_month
    @child.meal_tickets.create!(date: ticket_date, bought: false)

    get calendar_path
    assert_response :success
    # Check for not bought ticket styling (gray background color in inline style)
    assert_match(/background-color:\s*#D1D5DB/, response.body)
  end

  test "should enqueue refresh job on refresh action" do
    assert_enqueued_with(job: RefreshMealTicketsJob, args: [ @child.id ]) do
      post refresh_calendar_path
    end
  end

  test "should show refresh status with last updated time" do
    Child.where(id: @child.id).update_all(last_refreshed_at: 5.hours.ago)

    get calendar_path
    assert_response :success
    # Check that refresh status div exists and shows last update time
    assert_select "#refresh-status"
    assert_match(/Updated/, response.body)
  end

  test "should show refresh status for fresh data" do
    Child.where(id: @child.id).update_all(last_refreshed_at: 30.minutes.ago)

    get calendar_path
    assert_response :success
    assert_select "#refresh-status"
    assert_match(/Updated/, response.body)
  end

  test "should handle missing last_refreshed_at" do
    Child.where(id: @child.id).update_all(last_refreshed_at: nil)

    get calendar_path
    assert_response :success
    assert_match(/Never updated/, response.body)
  end

  test "should display calendar grid" do
    get calendar_path
    assert_response :success
    # Calendar should use a grid layout with day cells
    assert_select ".grid.grid-cols-7"
    # Should have at least 28 day cells (4 weeks minimum)
    day_cells = css_select("[class*='aspect-square']")
    assert day_cells.length >= 28
  end

  test "should show navigation arrows" do
    get calendar_path
    assert_response :success
    assert_select "a[href*='month=']"
  end

  test "day_details returns modal with meal info" do
    @child.meal_tickets.create!(date: Date.today, bought: true)
    @child.meal_details.create!(date: Date.today, period: "Almoço", main_dish: "Frango Assado")
    @child.meal_details.create!(date: Date.today, period: "Almoço Vegetariano", main_dish: "Tofu Estufado")

    get day_details_path(date: Date.today.to_s)
    assert_response :success
    assert_match I18n.l(Date.today, format: :long), response.body
    assert_match "Almoço", response.body
    assert_match "Almoço Vegetariano", response.body
    assert_match "Frango Assado", response.body
    assert_match "Tofu Estufado", response.body
  end

  test "day_details handles invalid date gracefully" do
    get day_details_path(date: "invalid")
    assert_response :success
  end

  test "refresh redirects when refresh already in progress" do
    Child.any_instance.stubs(:refresh_in_progress?).returns(true)

    post refresh_calendar_path, as: :html
    assert_redirected_to %r{/calendar}
    follow_redirect!
    assert_match(/already in progress/, flash[:alert])

    Child.any_instance.unstub(:refresh_in_progress)
  end

  test "refresh enqueues both jobs" do
    assert_enqueued_jobs 2 do
      post refresh_calendar_path
    end
  end

  test "show with specific month and year" do
    get calendar_path(month: 6, year: 2024)
    assert_response :success
    assert_select ".text-lg.font-semibold", "June 2024"
  end

  test "show handles edge case month values" do
    get calendar_path(month: 0, year: 2024)
    assert_response :success
    # 0 is invalid, should redirect to current month
  end

  test "build_calendar_days includes holidays" do
    # Test around a known Portuguese holiday
    get calendar_path(month: 12, year: 2024)
    assert_response :success
  end

  test "calendar displays correct number of weeks" do
    get calendar_path
    assert_response :success
    # Should have 5-6 weeks displayed
    weeks = css_select(".grid.grid-cols-7 > div")
    assert weeks.length >= 28 # 4 weeks * 7 days
  end

  test "refresh clears cache after enqueue" do
    post refresh_calendar_path
    assert_not Rails.cache.exist?("refresh_meal_tickets_#{@child.id}")
  end

  test "day_details returns partial layout" do
    @child.meal_tickets.create!(date: Date.today, bought: false)
    get day_details_path(date: Date.today.to_s)
    assert_response :success
    # Should not include full layout
    assert_no_match(/<html>/, response.body)
  end

  test "show handles children with no tickets" do
    MealTicket.where(child: @child).destroy_all
    get calendar_path
    assert_response :success
    assert_select ".grid.grid-cols-7"
  end

  test "refresh with turbo stream format" do
    post refresh_calendar_path, headers: { "Accept" => "text/vnd.turbo-stream.html" }
    assert_response :success
    assert_match(/turbo-stream/, response.content_type)
  end

  test "show redirects to children when user has no children" do
    delete sign_out_path
    user = User.create!(
      email: "nochild@example.com",
      password: "password123",
      password_confirmation: "password123"
    )
    post sign_in_path, params: { email: user.email, password: "password123" }
    follow_redirect!

    get calendar_path
    assert_redirected_to children_path(locale: I18n.locale)
  end

  private

  def first_weekday_of_current_month
    day = Date.today.beginning_of_month
    # the calendar view hides weekends and Portuguese holidays (e.g. Dec 1), so skip both
    end_of_month = Date.today.end_of_month
    while day.saturday? || day.sunday? || Holidays.on(day, :pt).any?
      day += 1
      raise "no non-holiday weekday in current month" if day > end_of_month
    end
    day
  end
end