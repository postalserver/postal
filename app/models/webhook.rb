# frozen_string_literal: true

# == Schema Information
#
# Table name: webhooks
#
#  id           :integer          not null, primary key
#  all_events   :boolean          default(FALSE)
#  enabled      :boolean          default(TRUE)
#  last_used_at :datetime
#  name         :string(255)
#  sign         :boolean          default(TRUE)
#  url          :string(255)
#  uuid         :string(255)
#  created_at   :datetime
#  updated_at   :datetime
#  server_id    :integer
#
# Indexes
#
#  index_webhooks_on_server_id  (server_id)
#

class Webhook < ApplicationRecord

  include HasUUID

  belongs_to :server
  has_many :webhook_events, dependent: :destroy
  has_many :webhook_requests

  validates :name, presence: true
  validates :url, presence: true, format: { with: /\Ahttps?:\/\/[a-z0-9\-._?=&\/+:%@]+\z/i, allow_blank: true }

  scope :enabled, -> { where(enabled: true) }

  after_save :save_events
  after_save :destroy_events_when_all_events_enabled

  def events
    @events ||= webhook_events.map(&:event)
  end

  def events=(value)
    @events = value.map(&:to_s).select(&:present?)
  end

  private

  def save_events
    return unless @events

    @events.each do |event|
      webhook_events.where(event: event).first_or_create!
    end

    webhook_events.where.not(event: @events).destroy_all
  end

  def destroy_events_when_all_events_enabled
    return unless all_events

    webhook_events.destroy_all
  end

end
