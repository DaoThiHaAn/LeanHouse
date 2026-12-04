class House < ApplicationRecord
  has_one_attached :regulation_file
  belongs_to :landlord, inverse_of: :houses, counter_cache: :houses_count
  has_many :floors, inverse_of: :house, dependent: :destroy
  has_many :rooms, through: :floors, dependent: :destroy
  has_many :beds, through: :rooms, dependent: :destroy
  has_many :services, inverse_of: :house, dependent: :destroy
  has_many :service_variants, through: :services
  has_many :assets, through: :rooms
  has_many :contracts,  inverse_of: :house, dependent: :destroy
  has_many :requests,   inverse_of: :house, dependent: :destroy
  has_many :vehicles,   inverse_of: :house, dependent: :destroy
  has_many :invoices,   inverse_of: :house, dependent: :destroy
  has_many :service_usage_logs, through: :rooms

  # Rails auto generates helper methods for enum values
  enum :mode, { room: "room", bed: "bed" }

  validates :name, :mode, :address_l1, :address_l2, :address_l3, :floors_count, presence: true
  validates :floors_count, numericality: { only_integer: true, greater_than_or_equal_to: 0, less_than_or_equal_to: 50 }
  validate :validate_regulation_file
  validates :mode, inclusion: { in: modes.keys }
  validates :inv_creation_date, numericality: { only_integer: true, greater_than_or_equal_to: 1, less_than_or_equal_to: 31 }

  after_create :increment_landlord_deleted_houses_count, if: :is_deleted?
  after_update :adjust_landlord_deleted_houses_count, if: :saved_change_to_is_deleted?
  after_destroy :decrement_landlord_deleted_houses_count, if: :is_deleted?

  scope :active, -> { where(is_deleted: false) }
  scope :deleted, -> { where(is_deleted: true) }
  scope :sorted, -> { order(name: :asc) }
  scope :by_mode, ->(mode) { where(mode: mode) if modes.key?(mode) }

  scope :search, ->(query) do
    return all if query.blank?
    query = "%#{sanitize_sql_like(query)}%"

    where(
        "unaccent(name) ILIKE unaccent(:query)
        OR unaccent(address_l1) ILIKE unaccent(:query)
        OR unaccent(address_l2) ILIKE unaccent(:query)
        OR unaccent(address_l3) ILIKE unaccent(:query)",
        query: query
      )
  end

  scope :by_state, ->(state) do
    return all if state.blank?

    case state
    when "available"
      where(
        id: Room.where(deleted: false)
                .joins(:floor)
                .group("floors.house_id")
                .having("SUM(rooms.max_slots) > SUM(rooms.tenants_count)")
                .select("floors.house_id")
      )
    when "full"
      where(
        id: Room.where(deleted: false)
                .joins(:floor)
                .group("floors.house_id")
                .having("SUM(rooms.max_slots) > 0 AND SUM(rooms.max_slots) <= SUM(rooms.tenants_count)")
                .select("floors.house_id")
      )
    when "not_empty", "occupied"
      where(
        id: Room.where(deleted: false)
                .joins(:floor)
                .group("floors.house_id")
                .having("SUM(rooms.tenants_count) > 0")
                .select("floors.house_id")
      )
    when "empty"
      where.not(
        id: Room.where(deleted: false)
                .joins(:floor)
                .where("rooms.tenants_count > 0")
                .select("floors.house_id")
      )
    when "room"
      where(mode: :room)
    when "bed"
      where(mode: :bed)
    else
      all
    end
  end

  scope :by_invoice_status, ->(status) do
    return all if status.blank?

    case status
    when "has_unpaid"
      where(
        id: Invoice.kept
                   .where(status: %w[pending overdue])
                   .select(:house_id)
      )
    when "all_paid"
      with_invoices = Invoice.kept.select(:house_id)
      with_unpaid = Invoice.kept.where(status: %w[pending overdue]).select(:house_id)
      where(id: with_invoices).where.not(id: with_unpaid)
    else
      all
    end
  end

  def unpaid_invoices_count
    invoices.kept.where(status: %w[pending overdue]).count
  end

  def has_unpaid_invoices?
    invoices.kept.where(status: %w[pending overdue]).exists?
  end

  def has_overdue_contracts_without_renewal?
    active_tenant_ids = currently_linked_tenant_ids
    return false if active_tenant_ids.empty?

    active_contract_tenant_ids = contracts.where(tenant_id: active_tenant_ids, end_date: nil)
                                          .where("contracts.due_date >= ?", Date.current)
                                          .select(:tenant_id)

    contracts.where(tenant_id: active_tenant_ids)
             .where("contracts.due_date < ?", Date.current)
             .where.not(tenant_id: active_contract_tenant_ids)
             .exists?
  end

  def has_contract_attention?
    has_overdue_contracts_without_renewal?
  end

  # MODEL METHODS

  def reach_max_floors?
    floors_count.to_i == 50
  end

  def occupancy_rate
    slots = total_slots

    return 0 if slots.zero?
    ((occupied_slots.to_f / slots) * 100).round(2)
  end

  def total_slots
    rooms.sum(:max_slots)
  end

  def occupied_slots
    rooms.sum(:tenants_count)
  end

  def total_rooms
    floors.sum(:rooms_count)
  end

  def soft_delete!
    update!(is_deleted: true)
  end

  def can_delete?
    !has_staying_tenants? && !requests.where(status: %i[pending handling]).exists?
  end

  def can_change_mode?
    !has_staying_tenants?
  end

  def has_staying_tenants?
    occupied_slots.positive?
  end
  alias_method :has_occupied_rooms?, :has_staying_tenants?

  def full_address
    [ address_l3, address_l2, address_l1 ].compact_blank.join(", ")
  end

  def full?
    !non_full?
  end

  def non_full?
    if rooms.loaded?
      rooms.any?(&:available?)
    else
      rooms.active.available.exists?
    end
  end

  # Returns active, available rental units with their location preloaded.
  # @return [Array<RentalUnit>]
  def available_rental_units
    if room?
      RentalUnit
        .where(rentable_type: "Room")
        .joins("INNER JOIN rooms ON rooms.id = rental_units.rentable_id")
        .joins("INNER JOIN floors ON floors.id = rooms.floor_id")
        .where(
          floors: { house_id: id },
          rooms: { deleted: false }
        )
        .where("rooms.tenants_count < rooms.max_slots")
        .includes(rentable: :floor)
        .order("floors.position ASC, rooms.name ASC")
    else
      RentalUnit
        .where(rentable_type: "Bed")
        .joins("INNER JOIN beds ON beds.id = rental_units.rentable_id")
        .joins("INNER JOIN rooms ON rooms.id = beds.room_id")
        .joins("INNER JOIN floors ON floors.id = rooms.floor_id")
        .where(
          floors: { house_id: id },
          rooms: { deleted: false },
          beds: { deleted: false, is_available: true }
        )
        .includes(rentable: { room: :floor })
        .order("floors.position ASC, rooms.name ASC, beds.name ASC")
    end
  end

  def all_linked_tenants(signed_contract:)
    rentable_records = room? ? rooms : beds
    rental_units = RentalUnit.where(rentable: rentable_records)

    Tenant
      .includes(:user, :contracts)
      .joins(:tenant_stays)
      .where(tenant_stays: {
        rental_unit_id: rental_units,
        checkout_at: nil,
        has_contract: signed_contract
      })
      .name_sorted
      .distinct
  end

  # @return [Array<Integer>] all tenant IDs currently staying in this house (checkout_at is nil)
  def currently_linked_tenant_ids
    rentable_records = room? ? rooms : beds
    rental_units = RentalUnit.where(rentable: rentable_records)
    TenantStay.staying.where(rental_unit_id: rental_units).pluck(:tenant_id).uniq
  end

  def tenant_summary_stats
    signed = all_linked_tenants(signed_contract: true).size
    unsigned = all_linked_tenants(signed_contract: false).size
    total_occupied = signed + unsigned
    total = total_slots
    vacant = [ total - total_occupied, 0 ].max
    pending_requests = requests.where(status: :pending).count

    {
      total_tenants: total_occupied,
      signed_count: signed,
      unsigned_count: unsigned,
      vacant_slots: vacant,
      pending_requests_count: pending_requests
    }
  end

  def asset_summary_stats
    LandlordAssetStatsService.call(house: self)
  end

  def available_asset_categories
    assets.distinct.order(:category).pluck(:category).compact.map do |cat|
      [ I18n.t("enums.asset.categories.#{cat}", default: cat.humanize), cat ]
    end
  end

  def vehicle_summary_stats
    LandlordVehicleStatsService.call(house: self)
  end

  # @param tenant_id [int]
  # @return [TenantStay]: the object that show a tenant is actually living in the house
  def tenant_stay_for(tenant_id)
    rental_units = RentalUnit.where(
      rentable: room? ? rooms : beds
    )

    TenantStay
      .staying
      .find_by(rental_unit_id: rental_units, tenant_id: tenant_id)
  end

  # @param tenant_id [int]
  # @return [TenantStay, nil]: the most recent stay (current or past checkout) of tenant in this house
  def historical_tenant_stay_for(tenant_id)
    rental_units = RentalUnit.where(
      rentable: room? ? rooms : beds
    )

    TenantStay
      .where(rental_unit_id: rental_units, tenant_id: tenant_id)
      .order(checkin_at: :desc, id: :desc)
      .first
  end

  # @return [Array<Contract>] all contracts of the current staying tenants
  def all_current_contracts
    rentable_records = room? ? rooms : beds
    rental_units = RentalUnit.where(rentable: rentable_records)
    contracts
      .includes(tenant: :user)
      .joins(tenant: :tenant_stays)
      .where(tenant_stays: {
        rental_unit_id: rental_units,
        checkout_at: nil
      })
      .distinct
  end

  # Returns an array of hashes representing active staying tenants in the house
  # Each entry contains:
  #   tenant: Tenant
  #   user: User
  #   stay: TenantStay
  #   rental_unit: RentalUnit
  #   room: Room
  #   bed: Bed (if in bed mode)
  #   location: String (e.g., "Phòng 101, Tầng 1" or "Giường 1, Phòng 101, Tầng 1")
  def all_staying_tenants_list
    rentable_records = room? ? rooms : beds
    rental_units = RentalUnit.where(rentable: rentable_records)

    stays = TenantStay
      .staying
      .where(rental_unit_id: rental_units)
      .includes(tenant: :user, rental_unit: [ :rentable ])

    stays.map do |stay|
      rental_unit = stay.rental_unit
      room = rental_unit.room
      bed = rental_unit.bed
      {
        tenant: stay.tenant,
        user: stay.tenant.user,
        stay: stay,
        rental_unit: rental_unit,
        room: room,
        bed: bed,
        location: rental_unit.location_info
      }
    end.compact.uniq { |item| item[:tenant].id }.sort_by { |item| [ item[:room].name.to_s, item[:user].fullname.to_s ] }
  end

  private

  def validate_regulation_file
    return unless regulation_file.attached?

    unless regulation_file.content_type == "application/pdf"
      errors.add(
        :regulation_file, :invalid_file)
    end

    if regulation_file.byte_size > 50.megabytes
      errors.add(:regulation_file, :too_large)
    end
  end

  def increment_landlord_deleted_houses_count
    return unless landlord_id

    Landlord.increment_counter(:deleted_houses_count, landlord_id)
    if association(:landlord).loaded?
      landlord.deleted_houses_count = (landlord.deleted_houses_count || 0) + 1
    end
  end

  def decrement_landlord_deleted_houses_count
    return unless landlord_id

    Landlord.where(id: landlord_id).where("deleted_houses_count > 0").update_all("deleted_houses_count = deleted_houses_count - 1")
    if association(:landlord).loaded?
      landlord.deleted_houses_count = [ (landlord.deleted_houses_count || 1) - 1, 0 ].max
    end
  end

  def adjust_landlord_deleted_houses_count
    if is_deleted?
      increment_landlord_deleted_houses_count
    else
      decrement_landlord_deleted_houses_count
    end
  end
end
