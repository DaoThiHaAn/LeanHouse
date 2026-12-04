# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class HouseNavBroadcasterTest < ActiveSupport::TestCase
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
  end

  test "broadcast_now broadcasts replacements for both invoices and contracts indicators" do
    broadcast_targets = []

    Turbo::StreamsChannel.stub :broadcast_replace_to, ->(stream, *rest, **options) {
      assert_equal @house, stream
      assert_equal [ :secondary_nav ], rest
      broadcast_targets << options[:target]
    } do
      HouseNavBroadcaster.broadcast_now(@house.id)
    end

    assert_includes broadcast_targets, "house_#{@house.id}_invoices_indicator"
    assert_includes broadcast_targets, "house_#{@house.id}_contracts_indicator"
  end

  test "broadcast_now handles blank or invalid house_id safely" do
    assert_nil HouseNavBroadcaster.broadcast_now(nil)
    assert_nil HouseNavBroadcaster.broadcast_now(999_999)
  end
end
