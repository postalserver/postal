# frozen_string_literal: true

require "rails_helper"

module MessageDequeuer

  RSpec.describe InitialProcessor do
    let(:server) { create(:server) }
    let(:logger) { TestLogger.new }
    let(:route) { create(:route, server: server) }
    let(:message) { MessageFactory.incoming(server, route: route) }
    let(:queued_message) { create(:queued_message, :locked, message: message) }

    subject(:processor) { described_class.new(queued_message, logger: logger) }

    it "has state when not given any" do
      expect(processor.state).to be_a State
    end

    context "when associated message does not exist" do
      let(:queued_message) { create(:queued_message, :locked, message_id: 12_345) }

      it "logs" do
        processor.process
        expect(logger).to have_logged(/unqueue because backend message has been removed/)
      end

      it "removes from queued message" do
        processor.process
        expect { queued_message.reload }.to raise_error(ActiveRecord::RecordNotFound)
      end
    end

    context "when the connection to the message database fails while loading the message" do
      let(:error) { Mysql2::Error::ConnectionError.new("Server has gone away") }

      before do
        queued_message
        allow(Postal::MessageDB::Message).to receive(:find_one).and_raise(error)
        allow(SingleMessageProcessor).to receive(:process)
      end

      it "unlocks the queued message, schedules a retry and raises the error" do
        Timecop.freeze(Time.now.change(usec: 0)) do
          expect { processor.process }.to raise_error(error)
          expect(queued_message.reload).to have_attributes(locked_by: nil,
                                                           locked_at: nil,
                                                           attempts: 1,
                                                           retry_after: 5.minutes.from_now)
        end
        expect(logger).to have_logged(/could not load backend message: Mysql2::Error::ConnectionError: Server has gone away/)
        expect(logger).to have_logged(/message requeued for trying later/)
      end

      it "does not process the message" do
        expect { processor.process }.to raise_error(error)
        expect(SingleMessageProcessor).to_not have_received(:process)
      end

      it "is processed by a worker after the retry time once the database is available" do
        queued_message.unlock
        job = Worker::Jobs::ProcessQueuedMessagesJob.new(logger: logger)
        expect { job.call }.to raise_error(error)
        allow(Postal::MessageDB::Message).to receive(:find_one).and_call_original

        job.call
        expect(SingleMessageProcessor).to_not have_received(:process)

        Timecop.travel(6.minutes.from_now) { job.call }
        expect(SingleMessageProcessor).to have_received(:process).once.with(queued_message, any_args)
      end

      it "does not recreate a queued message which has since been removed" do
        QueuedMessage.find(queued_message.id).destroy
        expect { processor.process }.to raise_error(error)
        expect(QueuedMessage.exists?(queued_message.id)).to be false
        expect(logger).to have_logged(/not requeueing/)
        expect(logger).to_not have_logged(/message requeued/)
      end

      it "does not change a queued message which has since been locked by another worker" do
        QueuedMessage.find(queued_message.id).update!(locked_by: "worker2")
        expect { processor.process }.to raise_error(error)
        expect(queued_message.reload).to have_attributes(locked_by: "worker2",
                                                         locked_at: be_present,
                                                         attempts: 0,
                                                         retry_after: nil)
        expect(logger).to have_logged(/not requeueing/)
        expect(logger).to_not have_logged(/message requeued/)
      end

      it "does not log that the message was requeued if the retry cannot be saved" do
        allow(QueuedMessage).to receive(:transaction).and_raise(ActiveRecord::ConnectionNotEstablished)
        expect { processor.process }.to raise_error(ActiveRecord::ConnectionNotEstablished)
        expect(queued_message.reload).to be_locked
        expect(logger).to have_logged(/could not load backend message/)
        expect(logger).to_not have_logged(/message requeued/)
      end
    end

    context "when any other error occurs while loading the message" do
      it "raises the error and leaves the queued message locked" do
        queued_message
        allow(Postal::MessageDB::Message).to receive(:find_one).and_raise(Mysql2::Error, "Unknown column")
        expect { processor.process }.to raise_error(Mysql2::Error, "Unknown column")
        expect(queued_message.reload).to have_attributes(locked_by: "worker1", attempts: 0, retry_after: nil)
      end
    end

    context "when a database connection error is raised after the message has been passed for processing" do
      it "raises the error and leaves the queued message locked" do
        allow(SingleMessageProcessor).to receive(:process).and_raise(Mysql2::Error::ConnectionError, "Server has gone away")
        expect { processor.process }.to raise_error(Mysql2::Error::ConnectionError)
        expect(queued_message.reload).to have_attributes(locked_by: "worker1", attempts: 0, retry_after: nil)
      end
    end

    context "when the queued message is not ready for processing" do
      let(:queued_message) { create(:queued_message, :locked, message: message, retry_after: 1.hour.from_now) }

      it "logs" do
        processor.process
        expect(logger).to have_logged(/skipping because message isn't ready for processing/)
      end

      it "unlocks and keeps the queued message" do
        processor.process
        expect(queued_message.reload).to_not be_locked
      end
    end

    context "when there are no other batchable messages" do
      it "calls the single message processor for the initial message" do
        expect(SingleMessageProcessor).to receive(:process).with(queued_message,
                                                                 logger: logger,
                                                                 state: processor.state)
        processor.process
      end
    end

    context "when there are batchable messages" do
      before do
        @message2 = MessageFactory.incoming(server, route: route)
        @queued_message2 = create(:queued_message, message: @message2)
        @message3 = MessageFactory.incoming(server, route: route)
        @queued_message3 = create(:queued_message, message: @message3)
      end

      context "when postal.batch_queued_messages is enabled" do
        it "calls the single message process for the initial message and all batchable messages" do
          [queued_message, @queued_message2, @queued_message3].each do |msg|
            expect(SingleMessageProcessor).to receive(:process).with(msg,
                                                                     logger: logger,
                                                                     state: processor.state)
          end
          processor.process
        end
      end

      context "when postal.batch_queued_messages is disabled" do
        before do
          allow(Postal::Config.postal).to receive(:batch_queued_messages?) { false }
        end

        it "does not call the single message process more than once" do
          expect(SingleMessageProcessor).to receive(:process).once.with(queued_message,
                                                                        logger: logger,
                                                                        state: processor.state)
          processor.process
        end
      end
    end

    context "when an error occurs while finding batchable messages" do
      before do
        allow(queued_message).to receive(:batchable_messages) { 1 / 0 }
      end

      it "unlocks the queued message and raises the error" do
        expect { processor.process }.to raise_error(ZeroDivisionError)
        expect(queued_message.reload).to_not be_locked
      end
    end

    context "when finished" do
      it "notifies the state that processing is complete" do
        expect(processor.state).to receive(:finished)
        processor.process
      end
    end
  end

end
