# frozen_string_literal: true

require "rails_helper"

describe Postal::MessageDB::ConnectionPool do
  subject(:pool) { described_class.new }

  describe "#use" do
    it "yields a connection" do
      counter = 0
      pool.use do |connection|
        expect(connection).to be_a Mysql2::Client
        counter += 1
      end
      expect(counter).to eq 1
    end

    it "checks in a connection after the block has executed" do
      connection = nil
      pool.use do |c|
        expect(pool.connections).to be_empty
        connection = c
      end
      expect(pool.connections).to eq [connection]
    end

    it "checks in a connection if theres an error in the block" do
      expect do
        pool.use do
          raise StandardError
        end
      end.to raise_error StandardError
      expect(pool.connections).to match [kind_of(Mysql2::Client)]
    end

    it "does not check in connections when there is a connection error" do
      expect do
        pool.use do
          raise Mysql2::Error, "lost connection to server"
        end
      end.to raise_error Mysql2::Error
      expect(pool.connections).to eq []
    end

    it "retries the block once if there is a connection error" do
      clients_seen = []
      expect do
        pool.use do |client|
          clients_seen << client
          raise Mysql2::Error, "lost connection to server"
        end
      end.to raise_error Mysql2::Error
      expect(clients_seen.uniq.size).to eq 2
    end

    it "checks in the connection used by a successful retry" do
      attempts = 0
      connection = nil
      pool.use do |client|
        attempts += 1
        raise Mysql2::Error, "lost connection to server" if attempts == 1

        connection = client
      end
      expect(pool.connections).to eq [connection]
    end

    it "does not check in connections when the server closes the connection for inactivity" do
      expect do
        pool.use do
          raise Mysql2::Error, "The client was disconnected by the server because of inactivity."
        end
      end.to raise_error Mysql2::Error
      expect(pool.connections).to eq []
    end

    it "reuses a pooled connection that is still alive" do
      first = nil
      pool.use { |c| first = c }
      second = nil
      pool.use { |c| second = c }
      expect(second).to be first
    end

    it "discards a pooled connection that has been closed by the server" do
      dead = nil
      pool.use { |c| dead = c }

      # Simulate the server having dropped the idle connection: ping fails.
      allow(dead).to receive(:ping).and_return(false)

      fresh = nil
      pool.use { |c| fresh = c }

      expect(fresh).not_to be dead
      expect(pool.connections).to eq [fresh]
    end

    it "survives any number of pooled connections closed by the server" do
      fill_pool(5)
      close_on_server(pool.connections)

      expect(pool.use { |c| c.query("SELECT 1 AS one").first }).to eq("one" => 1)
      expect(pool.connections.size).to eq 1
    end

    it "keeps nothing in the pool when no connection can be established" do
      error = Mysql2::Error.new("Can't connect to server on '127.0.0.1' (115)")
      allow(Mysql2::Client).to receive(:new).and_raise(error)
      expect { pool.use { |c| c } }.to raise_error Mysql2::Error
      expect(pool.connections).to eq []

      allow(Mysql2::Client).to receive(:new).and_call_original
      expect(pool.use { |c| c.query("SELECT 1 AS one").first }).to eq("one" => 1)
    end

    # Uses the given number of connections at the same time, so that the pool holds as many afterwards
    def fill_pool(count)
      return if count.zero?

      pool.use { fill_pool(count - 1) }
    end

    # Closes the connections as the server does when they are idle for too long
    def close_on_server(connections)
      ids = connections.map(&:thread_id)
      admin = pool.send(:establish_connection)
      ids.each { |id| admin.query("KILL #{id}") }
      50.times do
        open_ids = admin.query("SHOW PROCESSLIST").map { |row| row["Id"] }
        break if (open_ids & ids).empty?

        sleep 0.1
      end
    ensure
      admin&.close
    end
  end
end
