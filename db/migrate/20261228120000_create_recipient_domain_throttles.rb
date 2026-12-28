# frozen_string_literal: true

class CreateRecipientDomainThrottles < ActiveRecord::Migration[8.1]

  def change
    create_table :recipient_domain_throttles do |t|
      t.string :name, limit: 50, null: false
      t.integer :ip_address_id, null: false, default: 0
      t.integer :message_count, null: false, default: 0
      t.datetime :window_started_at, null: false
      t.index [:name, :ip_address_id], unique: true
    end
  end

end
