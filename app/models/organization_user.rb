# frozen_string_literal: true

# == Schema Information
#
# Table name: organization_users
#
#  id              :integer          not null, primary key
#  admin           :boolean          default(FALSE)
#  all_servers     :boolean          default(TRUE)
#  user_type       :string(255)
#  created_at      :datetime
#  organization_id :integer
#  user_id         :integer
#

class OrganizationUser < ApplicationRecord

  belongs_to :organization
  belongs_to :user, polymorphic: true, optional: true

end
