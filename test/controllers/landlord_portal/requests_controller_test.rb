require "test_helper"

class LandlordPortal::RequestsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @landlord_user = User.create!(
      fullname: "Landlord Nguyen",
      tel: "0901234567",
      password: "Password123",
      password_confirmation: "Password123",
      role: "landlord",
      sex: "male",
      bday: 30.years.ago.to_date,
      address: "123 Landlord St",
      tel_verified_at: Time.current
    )
    @landlord = Landlord.find_or_create_by!(id: @landlord_user.id)

    @tenant_user = User.create!(
      fullname: "Tenant Le",
      tel: "0907654321",
      password: "Password123",
      password_confirmation: "Password123",
      role: "tenant",
      sex: "female",
      bday: 22.years.ago.to_date,
      address: "456 Tenant Rd",
      tel_verified_at: Time.current
    )
    @tenant = Tenant.find_or_create_by!(id: @tenant_user.id)

    @house = House.create!(
      landlord: @landlord,
      name: "Happy House",
      mode: :room,
      address_l1: "123 Main St",
      address_l2: "Ward 1",
      address_l3: "District 1",
      floors_count: 1,
      inv_creation_date: 1
    )

    @floor = @house.floors.create!(name: "Floor 1", position: 1, rooms_count: 1)
    @room = @floor.rooms.create!(name: "Room 101", max_slots: 2, tenants_count: 1, area: 25.0)
    @rental_unit = @room.create_rental_unit!(rent: 3_000_000, deposit: 3_000_000)
    @tenant_stay = TenantStay.create!(
      tenant: @tenant,
      rental_unit: @rental_unit,
      checkin_at: Date.current
    )

    @vehicle_req = VehicleRequest.new(
      license_plate: "59A-12345",
      vehicle_type: :motorbike,
      brand: "Honda",
      model: "Vision",
      consent_given_at: Time.current
    )
    @vehicle_req.registration_card_image.attach(
      io: File.open(Rails.root.join("test/fixtures/files/normal.png")),
      filename: "reg.png",
      content_type: "image/png"
    )
    @vehicle_req.vehicle_photo.attach(
      io: File.open(Rails.root.join("test/fixtures/files/normal.png")),
      filename: "photo.png",
      content_type: "image/png"
    )
    @vehicle_req.save!

    @landlord_request = Request.create!(
      tenant: @tenant,
      house: @house,
      requestable: @vehicle_req,
      status: :pending
    )
  end

  def sign_in_as(user)
    post handle_login_path, params: {
      user: {
        tel: user.tel,
        password: "Password123",
        role: user.role
      }
    }
  end

  test "landlord can view requests index page with stats cards" do
    sign_in_as(@landlord_user)

    get landlord_requests_path
    assert_response :success
    assert_select "h1", text: I18n.t("bar.request_handle")
    assert_select "#request_stats_grid"
    assert_select ".stat-card", count: 4
    assert_select ".stat-card-title", text: I18n.t("request.stats.pending")
    assert_select ".stat-card-title", text: I18n.t("request.stats.expiring_soon")
    assert_select "form[action='#{filtered_landlord_requests_path}']"
    assert_select "label[for='from_date']"
    assert_select "label[for='to_date']"
    assert_select "input[name='from_date'][max='#{Date.current}']"
    assert_select "input[name='to_date'][max='#{Date.current}'][value='#{Date.current}']"
    assert_select "select[name='house_id']"
    assert_select "select[name='status']"
    assert_select "select[name='request_type']"
    assert_select "turbo-frame#requests_table"
  end

  test "filtered returns requests matching sent time range with max today" do
    old_repair_req = RepairRequest.create!(
      title: "Broken Door",
      content: "Door lock is broken"
    )
    old_request = Request.create!(
      tenant: @tenant,
      house: @house,
      requestable: old_repair_req,
      status: :pending,
      created_at: 10.days.ago
    )

    sign_in_as(@landlord_user)

    # Filter for today only (@landlord_request created today)
    get filtered_landlord_requests_path,
        params: { from_date: Date.current.to_s, to_date: Date.current.to_s },
        headers: { "Turbo-Frame" => "requests_table" }
    assert_response :success
    assert_select "turbo-frame#requests_table"
    assert_select "tr#request_row_#{@landlord_request.id}"
    assert_select "tr#request_row_#{old_request.id}", count: 0

    # Filter for 10 days ago (old_request)
    get filtered_landlord_requests_path,
        params: { from_date: 11.days.ago.to_date.to_s, to_date: 9.days.ago.to_date.to_s },
        headers: { "Turbo-Frame" => "requests_table" }
    assert_response :success
    assert_select "tr#request_row_#{old_request.id}"
    assert_select "tr#request_row_#{@landlord_request.id}", count: 0
  end

  test "filtered returns request table partial with row expiry badge for landlord" do
    sign_in_as(@landlord_user)

    get filtered_landlord_requests_path, headers: { "Turbo-Frame" => "requests_table" }
    assert_response :success
    assert_select "turbo-frame#requests_table"
    assert_select "table tbody tr", count: 1
    assert_includes response.body, "Happy House"
    assert_includes response.body, "Tenant Le"
    assert_select ".badge.bg-light" # normal pending vehicle request
  end

  test "filtered returns table with unfound message in tbody when no matching requests" do
    sign_in_as(@landlord_user)

    get filtered_landlord_requests_path, params: { status: "completed" }, headers: { "Turbo-Frame" => "requests_table" }
    assert_response :success
    assert_select "turbo-frame#requests_table"
    assert_select "table thead th", count: 8
    assert_select "table tbody tr td", text: I18n.t("request.filter_empty")
  end

  test "landlord can view request detail modal with handle form" do
    sign_in_as(@landlord_user)

    get landlord_request_path(@landlord_request), headers: { "Turbo-Frame" => "request_detail_modal" }
    assert_response :success
    assert_select "turbo-frame#request_detail_modal"
    assert_select "#requestDetailModal"
    assert_select "#handle_request_form"
    assert_select "button[value='approved']"
    assert_includes response.body, "59A-12345"
  end

  test "landlord can approve a vehicle request" do
    sign_in_as(@landlord_user)

    assert_difference -> { Vehicle.count }, 1 do
      patch handle_landlord_request_path(@landlord_request),
            params: { decision: "approved" },
            as: :turbo_stream
    end

    assert_response :success
    assert_includes response.body, "request_stats_grid"
    @landlord_request.reload
    assert_equal "approved", @landlord_request.status
    assert_equal @landlord_user, @landlord_request.resolved_by
    assert_not_nil @landlord_request.resolved_at

    # Document should be purged
    assert_not @vehicle_req.reload.registration_card_image.attached?

    # Vehicle record should exist
    vehicle = Vehicle.last
    assert_equal "59A-12345", vehicle.license_plate
    assert_equal @tenant, vehicle.tenant
    assert_equal @house, vehicle.house
  end

  test "landlord can reject a request with reason" do
    sign_in_as(@landlord_user)

    patch handle_landlord_request_path(@landlord_request),
          params: { decision: "rejected", rejection_reason: "Ảnh chụp bị mờ không rõ biển số" },
          as: :turbo_stream

    assert_response :success
    @landlord_request.reload
    assert_equal "rejected", @landlord_request.status
    assert_equal "Ảnh chụp bị mờ không rõ biển số", @landlord_request.rejection_reason
    assert_equal @landlord_user, @landlord_request.resolved_by

    # Document should be purged
    assert_not @vehicle_req.reload.registration_card_image.attached?
  end

  test "landlord cannot reject a request without reason" do
    sign_in_as(@landlord_user)

    patch handle_landlord_request_path(@landlord_request),
          params: { decision: "rejected", rejection_reason: "" },
          as: :turbo_stream

    assert_response :unprocessable_entity
    assert_equal "pending", @landlord_request.reload.status
  end

  test "landlord cannot handle an already resolved request" do
    @landlord_request.update!(status: :approved, resolved_by: @landlord_user, resolved_at: Time.current)
    sign_in_as(@landlord_user)

    patch handle_landlord_request_path(@landlord_request),
          params: { decision: "rejected", rejection_reason: "Already done" },
          as: :turbo_stream

    assert_response :unprocessable_entity
  end

  test "landlord can handle and complete a repair request" do
    repair_req = RepairRequest.create!(title: "Hỏng vòi sen", content: "Vòi sen không chảy nước")
    repair_request = Request.create!(
      tenant: @tenant,
      house: @house,
      requestable: repair_req,
      status: :pending
    )

    sign_in_as(@landlord_user)

    # 1. View Detail Modal
    get landlord_request_path(repair_request), headers: { "Turbo-Frame" => "request_detail_modal" }
    assert_response :success
    assert_includes response.body, "Hỏng vòi sen"
    assert_select "button[value='handling']"

    # 2. Start Handling
    patch handle_landlord_request_path(repair_request),
          params: { decision: "handling" },
          as: :turbo_stream

    assert_response :success
    repair_request.reload
    assert_equal "handling", repair_request.status
    assert_equal @landlord_user, repair_request.resolved_by

    # 3. Complete Repair
    patch handle_landlord_request_path(repair_request),
          params: { decision: "completed" },
          as: :turbo_stream

    assert_response :success
    repair_request.reload
    assert_equal "completed", repair_request.status
  end

  test "tenant typing landlord portal url on purpose is forbidden with access denied" do
    sign_in_as(@tenant_user)

    get landlord_requests_path
    assert_response :forbidden
    assert_includes response.body, "Truy Cập Bị Từ Chối!"
  end

  test "landlord approving leave house request fails when tenant has pending invoices" do
    leave_req = LeaveHouseRequest.create!
    leave_request = Request.create!(
      tenant: @tenant,
      house: @house,
      requestable: leave_req,
      status: :pending
    )

    @house.invoices.create!(
      code: "HD-LEAVE-PENDING-01",
      title: "Hóa đơn rời nhà chưa trả",
      room: @room,
      tenant: @tenant,
      created_by: @landlord_user,
      billing_month: Date.current.beginning_of_month,
      due_date: Date.current + 5.days,
      invoice_type: :custom,
      status: :pending,
      subtotal: 500_000,
      total_amount: 500_000
    )

    sign_in_as(@landlord_user)

    patch handle_landlord_request_path(leave_request),
          params: { decision: "approved" },
          as: :turbo_stream

    assert_response :unprocessable_entity
    assert_equal "pending", leave_request.reload.status
    assert_nil @tenant_stay.reload.checkout_at
  end

  test "navbar renders dynamic badge with pending count for landlord when pending requests exist" do
    sign_in_as(@landlord_user)
    get landlord_requests_path

    assert_response :success
    assert_select "#landlord_requests_nav_badge .admin-nav-badge", text: "1"
    assert_select "turbo-cable-stream-source[signed-stream-name]"
  end

  test "navbar renders empty badge container when no pending requests" do
    @landlord_request.update!(status: :approved, resolved_by: @landlord_user, resolved_at: Time.current)
    sign_in_as(@landlord_user)
    get landlord_requests_path

    assert_response :success
    assert_select "#landlord_requests_nav_badge"
    assert_select "#landlord_requests_nav_badge .admin-nav-badge", count: 0
  end

  test "handle turbo stream replaces landlord_requests_nav_badge" do
    sign_in_as(@landlord_user)
    patch handle_landlord_request_path(@landlord_request),
          params: { decision: "approved" },
          as: :turbo_stream

    assert_response :success
    assert_select "turbo-stream[action='replace'][target='landlord_requests_nav_badge']"
  end

  test "landlord request detail modal does not display documents purged notice when registration card image is purged by admin before review" do
    sign_in_as(@landlord_user)

    # Admin deletes registration card image via moderation, documents_purged_at is still nil
    @vehicle_req.registration_card_image.purge
    assert_nil @vehicle_req.reload.documents_purged_at
    assert_not @vehicle_req.registration_card_image.attached?

    get landlord_request_path(@landlord_request), headers: { "Turbo-Frame" => "request_detail_modal" }
    assert_response :success
    assert_select ".alert", text: /#{Regexp.escape(I18n.t("request.documents_purged"))}/, count: 0
    assert_select "span.text-secondary.fst-italic", text: I18n.t("not_available")
  end

  test "landlord request detail modal displays documents purged notice when documents were purged after review" do
    sign_in_as(@landlord_user)

    # Landlord reviews/approves or request expires, auto-purging documents and setting documents_purged_at
    @vehicle_req.purge_documents!
    assert @vehicle_req.reload.documents_purged_at.present?
    assert_not @vehicle_req.registration_card_image.attached?

    get landlord_request_path(@landlord_request), headers: { "Turbo-Frame" => "request_detail_modal" }
    assert_response :success
    assert_select ".alert", text: /#{Regexp.escape(I18n.t("request.documents_purged"))}/, count: 1
  end
end
