# frozen_string_literal: true

require "rails_helper"

RSpec.describe DNSResolver::DeliveryDNS do
  subject(:resolver) { DNSResolver.new(["127.0.0.1"]) }
  let(:target) { Resolv::DNS::Name.create("target.test.") }

  # Exercise Resolv's actual handling of response codes without using public DNS.
  def lookup(tcp: false, &answer)
    udp = UDPSocket.new
    udp.bind("127.0.0.1", 0)
    port = udp.addr[1]
    stub_const("Resolv::DNS::Port", port)
    allow(Postal::Config.dns).to receive(:timeout).and_return(1.0)
    listener = TCPServer.new("127.0.0.1", port) if tcp
    server = Thread.new do
      data, from = udp.recvfrom(4096)
      reply = Resolv::DNS::Message.decode(data)
      reply.qr = 1
      if tcp
        reply.tc = 1
        udp.send(reply.encode, 0, from[3], from[1])
        client = listener.accept
        reply = Resolv::DNS::Message.decode(client.read(client.read(2).unpack1("n")))
        reply.qr = 1
      end

      answer.call(reply)
      if tcp
        data = reply.encode
        client.write([data.bytesize].pack("n") + data)
      else
        udp.send(reply.encode, 0, from[3], from[1])
      end
    ensure
      client&.close
    end
    resolver.mx("recipient.test", strict: true)
  ensure
    server&.kill&.join
    listener&.close
    udp&.close
  end

  it "distinguishes NXDOMAIN from an empty NOERROR answer" do
    expect { lookup { |reply| reply.rcode = Resolv::DNS::RCode::NXDomain } }.to raise_error(DNSResolver::NXDomain)
    expect(lookup { |reply| reply.rcode = Resolv::DNS::RCode::NoError }).to eq []
  end

  it "reports SERVFAIL and REFUSED as temporary errors" do
    expect { lookup { |reply| reply.rcode = Resolv::DNS::RCode::ServFail } }.to raise_error(DNSResolver::TemporaryError, /SERVFAIL/)
    expect { lookup { |reply| reply.rcode = Resolv::DNS::RCode::Refused } }.to raise_error(DNSResolver::TemporaryError, /REFUSED/)
  end

  it "checks the TCP response after a truncated UDP answer" do
    expect { lookup(tcp: true) { |reply| reply.rcode = Resolv::DNS::RCode::NXDomain } }.to raise_error(DNSResolver::NXDomain)
  end

  it "does not trust a negative response for a different name" do
    expect do
      lookup do |reply|
        reply.question.clear
        reply.add_question("other.test.", Resolv::DNS::Resource::IN::MX)
        reply.rcode = Resolv::DNS::RCode::NXDomain
      end
    end.to raise_error(DNSResolver::TemporaryError)
  end

  it "does not treat a referral as an empty MX answer" do
    expect do
      lookup { |reply| reply.add_authority("recipient.test.", 60, Resolv::DNS::Resource::IN::NS.new(target)) }
    end.to raise_error(DNSResolver::TemporaryError)
  end

  it "preserves a Null MX at the end of a CNAME chain" do
    records = lookup do |reply|
      reply.add_answer("recipient.test.", 60, Resolv::DNS::Resource::IN::CNAME.new(target))
      reply.add_answer(target, 60, Resolv::DNS::Resource::IN::MX.new(0, Resolv::DNS::Name.create(".")))
    end
    expect(records).to eq [[0, ""]]
  end

  it "does not treat an incomplete CNAME answer as absence of MX" do
    expect do
      lookup { |reply| reply.add_answer("recipient.test.", 60, Resolv::DNS::Resource::IN::CNAME.new(target)) }
    end.to raise_error(DNSResolver::TemporaryError)
  end
end
