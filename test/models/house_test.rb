require "test_helper"

class HouseTest < ActiveSupport::TestCase
  setup do
    @landlord_user = User.create!(
      fullname: "Landlord Tran",
      tel: "0901112222",
      password: "Password123",
      password_confirmation: "Password123",
      role: "landlord",
      sex: "female",
      bday: 32.years.ago.to_date,
      address: "123 Landlord Ave",
      tel_verified_at: Time.current
    )
    @landlord = Landlord.find_or_create_by!(id: @landlord_user.id)

    # House 1: Occupied & available (2 rooms, 1 tenant / 4 slots)
    @house_occupied = House.create!(
      landlord: @landlord,
      name: "House Alpha",
      mode: :room,
      address_l1: "1 Alpha St",
      address_l2: "Ward A",
      address_l3: "District A",
      floors_count: 1,
      inv_creation_date: 1
    )
    floor1 = @house_occupied.floors.create!(name: "Tầng 1", position: 1)
    room1 = floor1.rooms.create!(name: "101", area: 20, max_slots: 2, tenants_count: 1)
    room1.create_rental_unit!(rent: 2_000_000, deposit: 2_000_000)
    room2 = floor1.rooms.create!(name: "102", area: 20, max_slots: 2, tenants_count: 0)
    room2.create_rental_unit!(rent: 2_000_000, deposit: 2_000_000)

    # House 2: Full (1 room, 2 tenants / 2 slots)
    @house_full = House.create!(
      landlord: @landlord,
      name: "House Beta",
      mode: :room,
      address_l1: "2 Beta St",
      address_l2: "Ward B",
      address_l3: "District B",
      floors_count: 1,
      inv_creation_date: 1
    )
    floor2 = @house_full.floors.create!(name: "Tầng 1", position: 1)
    room_f = floor2.rooms.create!(name: "201", area: 20, max_slots: 2, tenants_count: 2)
    room_f.create_rental_unit!(rent: 2_000_000, deposit: 2_000_000)

    # House 3: Completely empty (1 room, 0 tenants / 2 slots)
    @house_empty = House.create!(
      landlord: @landlord,
      name: "House Gamma",
      mode: :room,
      address_l1: "3 Gamma St",
      address_l2: "Ward G",
      address_l3: "District G",
      floors_count: 1,
      inv_creation_date: 1
    )
    floor3 = @house_empty.floors.create!(name: "Tầng 1", position: 1)
    room_e = floor3.rooms.create!(name: "301", area: 20, max_slots: 2, tenants_count: 0)
    room_e.create_rental_unit!(rent: 2_000_000, deposit: 2_000_000)
  end

  test "by_state(:not_empty) filters houses with tenants" do
    result = House.by_state("not_empty")
    assert_includes result, @house_occupied
    assert_includes result, @house_full
    assert_not_includes result, @house_empty
  end

  test "by_state(:available) filters houses with remaining slots" do
    result = House.by_state("available")
    assert_includes result, @house_occupied
    assert_includes result, @house_empty
    assert_not_includes result, @house_full
  end

  test "by_state(:full) filters houses completely filled" do
    result = House.by_state("full")
    assert_includes result, @house_full
    assert_not_includes result, @house_occupied
    assert_not_includes result, @house_empty
  end

  test "by_state(:empty) filters completely empty houses" do
    result = House.by_state("empty")
    assert_includes result, @house_empty
    assert_not_includes result, @house_occupied
    assert_not_includes result, @house_full
  end

  test "can_delete? returns true when house is empty and has no pending requests" do
    assert @house_empty.can_delete?
  end

  test "can_delete? returns false when house has staying tenants" do
    assert_not @house_occupied.can_delete?
  end

  test "can_delete? returns false when house has pending requests" do
    tenant_user = User.create!(
      fullname: "Tenant Request",
      tel: "0908889999",
      password: "Password123",
      password_confirmation: "Password123",
      role: "tenant",
      sex: "male",
      bday: 20.years.ago.to_date,
      address: "Tenant Rd",
      tel_verified_at: Time.current
    )
    tenant = Tenant.find_or_create_by!(id: tenant_user.id)
    rr = RepairRequest.create!(title: "Bong den hong", content: "Bong den phong 101 bi chay")
    @house_empty.requests.create!(tenant: tenant, requestable: rr, status: :pending)

    assert_not @house_empty.can_delete?
  end

  test "soft_delete! sets is_deleted to true and increments landlord deleted_houses_count" do
    assert_difference -> { @landlord.reload.deleted_houses_count }, 1 do
      @house_empty.soft_delete!
    end
    assert @house_empty.reload.is_deleted?
  end

  test "creating house with is_deleted true increments landlord deleted_houses_count" do
    assert_difference -> { @landlord.reload.deleted_houses_count }, 1 do
      House.create!(
        landlord: @landlord,
        name: "Already Deleted House",
        mode: :room,
        address_l1: "4 Gamma St",
        address_l2: "Ward G",
        address_l3: "District G",
        floors_count: 1,
        inv_creation_date: 1,
        is_deleted: true
      )
    end
  end

  test "destroying a deleted house decrements landlord deleted_houses_count" do
    @house_empty.soft_delete!
    assert_difference -> { @landlord.reload.deleted_houses_count }, -1 do
      @house_empty.destroy
    end
  end

  test "restoring a deleted house decrements landlord deleted_houses_count" do
    @house_empty.soft_delete!
    assert_difference -> { @landlord.reload.deleted_houses_count }, -1 do
      @house_empty.update!(is_deleted: false)
    end
  end

  test "full? returns true when house has no available slots and false otherwise" do
    assert @house_full.full?
    assert_not @house_full.non_full?

    assert_not @house_occupied.full?
    assert @house_occupied.non_full?

    assert_not @house_empty.full?
    assert @house_empty.non_full?
  end

  test "has_unpaid_invoices? returns true when pending or overdue invoices exist" do
    assert_not @house_occupied.has_unpaid_invoices?

    floor = @house_occupied.floors.first
    room = floor.rooms.first
    @house_occupied.invoices.create!(
      code: "HD-NAV-TEST-1",
      title: "Hóa đơn thử nghiệm",
      room: room,
      created_by: @landlord_user,
      billing_month: Date.current.beginning_of_month,
      due_date: Date.current + 5.days,
      invoice_type: :room,
      status: :pending,
      subtotal: 1_000_000,
      total_amount: 1_000_000
    )

    assert @house_occupied.has_unpaid_invoices?
  end

  test "has_contract_attention? returns true only for overdue contracts of current tenants without new renewal" do
    assert_not @house_occupied.has_contract_attention?

    tenant_user = User.create!(
      fullname: "Tenant Test",
      tel: "0909998877",
      password: "Password123",
      password_confirmation: "Password123",
      role: "tenant",
      sex: "female",
      bday: 25.years.ago.to_date,
      address: "123 Street",
      tel_verified_at: Time.current
    )
    tenant = Tenant.find_or_create_by!(id: tenant_user.id)
    unit1 = @house_occupied.rooms.first.rental_unit
    stay = TenantStay.create!(tenant: tenant, rental_unit: unit1, checkin_at: 1.year.ago, has_contract: true)

    contract = @house_occupied.contracts.build(
      name: "HD thuê phòng cũ",
      landlord: @landlord,
      tenant: tenant,
      landlord_citizen_id: "012345678901",
      tenant_citizen_id: "098765432109",
      start_date: 1.year.ago.to_date,
      due_date: 1.day.ago.to_date # overdue
    )
    contract.documents.attach(
      io: File.open(Rails.root.join("test/fixtures/files/normal.png")),
      filename: "doc1.png",
      content_type: "image/png"
    )
    contract.save!

    # 1. Overdue and no new contract -> true
    assert @house_occupied.has_overdue_contracts_without_renewal?
    assert @house_occupied.has_contract_attention?

    # 2. Tenant signs new contract (renewal) -> false
    new_contract = @house_occupied.contracts.build(
      name: "HD gia hạn mới",
      landlord: @landlord,
      tenant: tenant,
      landlord_citizen_id: "012345678901",
      tenant_citizen_id: "098765432109",
      start_date: Date.current,
      due_date: 6.months.from_now.to_date
    )
    new_contract.documents.attach(
      io: File.open(Rails.root.join("test/fixtures/files/normal.png")),
      filename: "doc2.png",
      content_type: "image/png"
    )
    new_contract.save!

    assert_not @house_occupied.reload.has_overdue_contracts_without_renewal?

    # 3. If new contract is destroyed but tenant checks out -> false
    new_contract.destroy!
    assert @house_occupied.reload.has_overdue_contracts_without_renewal?

    stay.update!(checkout_at: Time.current)
    assert_not @house_occupied.reload.has_overdue_contracts_without_renewal?
  end
end
