###
# Copyright Green River Data Group, Inc.
#
# License detail: https://github.com/greenriver/boston-cas/blob/stable/LICENSE.md
###

# frozen_string_literal: true

# munged out of https://gist.github.com/d11wtq/1176236
module Mail
  class DatabaseDelivery
    def initialize(parameters)
      @parameters = {}.merge(parameters)
      # Set per mail through delivery_method_options. It is not a setting of the sending method.
      @one_message_per_user = @parameters.delete(:one_message_per_user)
    end

    def deliver!(mail)
      is_html, body = content_and_type(mail)
      subject = ApplicationMailer.remove_prefix(mail.subject)
      from = mail[:from]&.to_s || ENV['DEFAULT_FROM']
      Rails.logger.fatal 'no DEFAULT_FROM specified in .env; mail cannot be sent' if from.nil?
      delivery_method_options = @parameters

      recipients(mail).each do |contact|
        next unless contact.notification_recipient?

        # store the "email" in the database
        message = ::Message.create(
          contact_id: contact.id,
          subject: subject,
          body: body,
          from: from,
          html: is_html,
        )
        user = contact.user
        next unless user.blank? || user.continuous_email_delivery?

        10.times do
          ::ImmediateMailer.immediate(message, contact.email, **delivery_method_options).deliver_now
          message.update(sent_at: Time.current, seen_at: Time.current)
          break
        rescue Net::SMTPAuthenticationError
          sleep 5
        end
      end
    end

    # A user's messages are read across all their contacts, so one copy per user is enough.
    def recipients(mail)
      contacts = Contact.where(email: mail[:to].addresses).order(:id).to_a
      return contacts unless @one_message_per_user

      contacts.uniq { |contact| [contact.user_id, (contact.id unless contact.user_id)] }
    end

    # save content as HTML if possible
    def content_and_type(mail)
      if mail.body.parts.any?
        html_part = mail.body.parts.find { |p| p.content_type.starts_with? 'text/html' }
        return [true, html_part.body.to_s] if html_part

        text_part = mail.body.parts.find { |p| p.content_type.starts_with? 'text/plain' }
        return [false, text_part.body.to_s] if text_part
      end
      body    = mail.body.to_s
      is_html = /\A<html>.*<\/html>\z/im === body.strip
      [is_html, body]
    end
  end
end
