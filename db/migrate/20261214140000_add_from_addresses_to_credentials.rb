# frozen_string_literal: true

class AddFromAddressesToCredentials < ActiveRecord::Migration[8.1]

  def change
    add_column :credentials, :from_addresses, :text
  end

end
