# frozen_string_literal: true

class ClearPendingEmailVerificationTokens < ActiveRecord::Migration[8.1]

  # Codes sent before this change were six digits long. Clear any which have
  # not been used so they can no longer be used, a new code is generated when
  # the verification e-mail is next requested.
  def up
    execute "UPDATE domains SET verification_token = NULL WHERE verification_method = 'Email' AND verified_at IS NULL"
  end

  def down
  end

end
