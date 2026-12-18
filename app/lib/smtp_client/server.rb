# frozen_string_literal: true

module SMTPClient
  class Server

    attr_reader :hostname
    attr_reader :port
    attr_accessor :ssl_mode

    def initialize(hostname, port: 25, ssl_mode: SSLModes::AUTO, addresses: nil)
      @hostname = hostname
      @port = port
      @ssl_mode = ssl_mode
      @addresses = addresses
    end

    # Return all IP addresses for this server by resolving its hostname.
    # IPv6 addresses will be returned first.
    #
    # @return [Array<SMTPClient::Endpoint>]
    def endpoints
      addresses = @addresses || (DNSResolver.local.aaaa(@hostname) + DNSResolver.local.a(@hostname))
      addresses.map { |ip| Endpoint.new(self, ip) }
    end

  end
end
