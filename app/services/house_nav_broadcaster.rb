# frozen_string_literal: true

class HouseNavBroadcaster
  def self.broadcast_later(house_id)
    return if house_id.blank?

    HouseNavBroadcastJob.perform_later(house_id)
  end

  def self.broadcast_now(house_id)
    return if house_id.blank?

    house = House.find_by(id: house_id)
    return unless house

    Turbo::StreamsChannel.broadcast_replace_to(
      house, :secondary_nav,
      target: "house_#{house.id}_invoices_indicator",
      partial: "layouts/shared_components/nav_indicator_invoices",
      locals: { house: house }
    )

    Turbo::StreamsChannel.broadcast_replace_to(
      house, :secondary_nav,
      target: "house_#{house.id}_contracts_indicator",
      partial: "layouts/shared_components/nav_indicator_contracts",
      locals: { house: house }
    )
  rescue StandardError => e
    Rails.logger.error("[HouseNavBroadcaster] Failed to broadcast nav indicator update for house #{house_id}: #{e.class}: #{e.message}")
  end
end
