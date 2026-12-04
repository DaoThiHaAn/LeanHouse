# frozen_string_literal: true

class HouseNavBroadcastJob < ApplicationJob
  queue_as :default

  def perform(house_id)
    HouseNavBroadcaster.broadcast_now(house_id)
  end
end
