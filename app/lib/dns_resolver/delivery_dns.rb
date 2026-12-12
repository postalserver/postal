# frozen_string_literal: true

class DNSResolver

  class DeliveryDNS < Resolv::DNS

    # Resolv turns NXDOMAIN and other non-zero response codes into empty
    # results. Inspect replies before that happens, only on our own requesters.
    # Leave retries, TCP fallback and resource extraction to Resolv.
    module CheckResponse

      def request(...)
        reply, name = super
        if reply.tc == 1
          return [reply, name] if reply.rcode == Resolv::DNS::RCode::NoError && !is_a?(Resolv::DNS::Requester::TCP)

          raise TemporaryError, "Truncated DNS response for #{name}"
        end

        unless reply.qr == 1 && reply.question.one? && reply.question.first.first == name
          raise TemporaryError, "Invalid DNS response for #{name}"
        end

        case reply.rcode
        when Resolv::DNS::RCode::NoError
          [reply, name]
        when Resolv::DNS::RCode::NXDomain
          raise NXDomain, name.to_s
        when Resolv::DNS::RCode::ServFail
          raise TemporaryError, "SERVFAIL for #{name}"
        when Resolv::DNS::RCode::Refused
          raise TemporaryError, "REFUSED for #{name}"
        else
          raise TemporaryError, "DNS response code #{reply.rcode} for #{name}"
        end
      end

    end

    def make_udp_requester
      super.extend(CheckResponse)
    end

    def make_tcp_requester(...)
      super.extend(CheckResponse)
    end

    # A referral or an incomplete CNAME chain isn't a negative answer.
    def extract_resources(reply, name, type)
      found = false
      super do |resource|
        found = true
        yield resource
      end
      return if found || reply.authority.any? { |_, _, record| record.is_a?(Resource::SOA) }
      return unless reply.answer.any? || reply.authority.any? { |_, _, record| record.is_a?(Resource::NS) }

      raise TemporaryError, "Incomplete DNS response for #{name}"
    end

  end

end
