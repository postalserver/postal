# frozen_string_literal: true

module Postal
  # Reports exceptions which have been rescued to any configured error tracking services.
  module ErrorReporter

    class << self

      # Report an exception
      #
      # @param exception [Exception] the exception to report
      # @param context [Hash] additional details to include with the exception
      # @return [void]
      def report(exception, context = {})
        Sentry.capture_exception(exception, extra: context) if defined?(Sentry)
        return unless defined?(Appsignal)

        Appsignal.report_error(exception) do |transaction|
          transaction.add_tags(context.compact)
        end
      end

    end

  end
end
