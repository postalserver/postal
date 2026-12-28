# frozen_string_literal: true

module Worker
  module Jobs
    class ProcessQueuedMessagesJob < BaseJob

      def call
        @lock_time = Time.current
        @locker = Postal.locker_name_with_suffix(SecureRandom.hex(8))

        find_ip_addresses
        find_saturated_throttles
        lock_message_for_processing
        obtain_locked_messages
        process_messages
        @messages_to_process
      end

      private

      # Returns an array of IP address IDs that are present on the host that is
      # running this job.
      #
      # @return [Array<Integer>]
      def find_ip_addresses
        ip_addresses = { 4 => [], 6 => [] }
        Socket.ip_address_list.each do |address|
          next if local_ip?(address.ip_address)

          ip_addresses[address.ipv4? ? 4 : 6] << address.ip_address
        end
        @ip_addresses = IPAddress.where(ipv4: ip_addresses[4]).or(IPAddress.where(ipv6: ip_addresses[6])).pluck(:id)
      end

      # Is the given IP address a local address?
      #
      # @param [String] ip
      # @return [Boolean]
      def local_ip?(ip)
        !!(ip =~ /\A(127\.|fe80:|::)/)
      end

      # Finds the recipient domain groups whose rate limit window is full, with the IP address
      # (nil when there is none) for which it is full. Messages to these domains are left in the
      # queue until the window ends, rather than being picked up again and again.
      #
      # @return [Array<Array(Array<String>, Integer)>]
      def find_saturated_throttles
        @saturated_throttles = RecipientDomainThrottle.saturated
      end

      # Obtain a queued message from the database for processing
      #
      # @return [void]
      def lock_message_for_processing
        loop do
          scope = QueuedMessage.where(ip_address_id: [nil, @ip_addresses])
                               .where(locked_by: nil, locked_at: nil)
                               .where(priority: Postal::Config.worker.minimum_priority..)
          @saturated_throttles.each do |domains, ip_address_id|
            scope = scope.where("domain IS NULL OR domain NOT IN (?) OR NOT (ip_address_id <=> ?)", domains, ip_address_id)
          end
          id = scope.order(priority: :desc, id: :asc)
                    .ready_with_delayed_retry
                    .pick(:id)
          break if id.nil?
          break if QueuedMessage.where(id: id)
                                .where(locked_by: nil, locked_at: nil)
                                .update_all(locked_by: @locker, locked_at: @lock_time) == 1
        end
      end

      # Get a full list of all messages which we can process (i.e. those which have just
      # been locked by us for processing)
      #
      # @return [void]
      def obtain_locked_messages
        @messages_to_process = QueuedMessage.where(locked_by: @locker, locked_at: @lock_time)
      end

      # Process the messages we obtained from the database
      #
      # @return [void]
      def process_messages
        @messages_to_process.each do |message|
          work_completed!
          MessageDequeuer.process(message, logger: logger)
        end
      end

    end
  end
end
