# frozen_string_literal: true

class ClearPendingEmailVerificationTokens < ActiveRecord::Migration[8.1]

  # Codes sent before this change were six digits long.
  # Regenerate them with the new format if they have not been used.
  def up
    Domain.where(verification_method: 'Email', verified_at: nil).find_each do |domain|
      domain.update_column(:verification_token, SecureRandom.alphanumeric(12, chars: VERIFICATION_CODE_CHARACTERS).scan(/.{4}/).join("-"))
    end
  end

  def down
  end

end
