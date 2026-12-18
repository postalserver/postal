# frozen_string_literal: true

# == Schema Information
#
# Table name: organization_ip_pools
#
#  id              :integer          not null, primary key
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  ip_pool_id      :integer
#  organization_id :integer
#

class OrganizationIPPool < ApplicationRecord

  belongs_to :organization
  belongs_to :ip_pool

end
