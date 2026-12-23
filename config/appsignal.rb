# frozen_string_literal: true

# This file is loaded by the AppSignal gem, which is only required when an AppSignal
# push API key is present in the Postal configuration.

Appsignal.configure do |config|
  config.activate_if_environment(Rails.env)
  config.name = "Postal"
  config.push_api_key = Postal::Config.logging.appsignal_push_api_key
  config.log = "stdout"

  # Requests to the API can contain the full content of e-mails and should not be shared.
  config.send_params = false
  config.send_session_data = false
end
