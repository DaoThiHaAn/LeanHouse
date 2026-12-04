require "test_helper"

class RoomTest < ActiveSupport::TestCase
  setup do
    @landlord_user = create_landlord(tel: "0901237788")
    @house = House.create!(
      landlord: @landlord_user.landlord,
      name: "Room Test House",
      mode: :room,
      address_l1: "123 Street",
      address_l2: "Ward 1",
      address_l3: "District 1",
      floors_count: 1,
      inv_creation_date: 1
    )
    @floor = @house.floors.create!(name: "Tầng 1", position: 1, rooms_count: 1)
    @room = @floor.rooms.create!(name: "101", max_slots: 2, tenants_count: 1, area: 25.0)
  end

  test "room requires unique name within the same floor" do
    duplicate_room = @floor.rooms.build(name: "101", max_slots: 2, tenants_count: 0, area: 20.0)
    assert_not duplicate_room.valid?
    assert duplicate_room.errors[:name].present?
  end

  test "tenants_count cannot exceed max_slots" do
    @room.tenants_count = 3 # max_slots is 2
    assert_not @room.valid?
    assert @room.errors[:tenants_count].present?
  end

  test "title_name formats properly" do
    assert_includes @room.title_name, "101"
  end

  test "calculates total_debt and unpaid_invoices_count accurately" do
    assert_equal 0, @room.total_debt
    assert_equal 0, @room.unpaid_invoices_count

    @house.invoices.create!(
      code: "HD-TEST-DEBT-1",
      title: "Hóa đơn tháng 1",
      room: @room,
      created_by: @landlord_user,
      billing_month: Date.current.beginning_of_month,
      due_date: Date.current + 5.days,
      invoice_type: :room,
      status: :pending,
      subtotal: 1_000_000,
      total_amount: 1_000_000
    )

    @house.invoices.create!(
      code: "HD-TEST-DEBT-2",
      title: "Hóa đơn tháng 2",
      room: @room,
      created_by: @landlord_user,
      billing_month: 1.month.ago.beginning_of_month,
      due_date: 1.month.ago + 5.days,
      invoice_type: :room,
      status: :overdue,
      subtotal: 500_000,
      total_amount: 500_000
    )

    @house.invoices.create!(
      code: "HD-TEST-DEBT-3",
      title: "Hóa đơn đã trả",
      room: @room,
      created_by: @landlord_user,
      billing_month: 2.months.ago.beginning_of_month,
      due_date: 2.months.ago + 5.days,
      invoice_type: :room,
      status: :paid,
      payment_method: :transfer,
      paid_at: 2.months.ago + 3.days,
      subtotal: 2_000_000,
      total_amount: 2_000_000
    )

    assert_equal 1_500_000, @room.total_debt
    assert_equal 2, @room.unpaid_invoices_count
  end
end
