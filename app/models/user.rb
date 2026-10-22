# frozen_string_literal: true

class User < ApplicationRecord
  has_secure_password

  has_many :meal_tickets, dependent: :destroy
  has_many :meal_details, dependent: :destroy
  has_many :saldo_records, dependent: :destroy
  has_many :notifications, dependent: :destroy
  has_many :push_subscriptions, dependent: :destroy
  has_many :school_years, dependent: :destroy
  has_many :children, dependent: :destroy

  validates :email, presence: true, uniqueness: true

  # Remember me token expiration (2 weeks)
  REMEMBER_EXPIRATION = 2.weeks

  # Generate a new remember token and save it
  def remember_me!
    update!(
      remember_token: SecureRandom.urlsafe_base64(32),
      remember_created_at: Time.current
    )
    remember_token
  end

  # Clear remember token
  def forget_me!
    update!(
      remember_token: nil,
      remember_created_at: nil
    )
  end

  # Check if remember token is valid (not expired)
  def remember_token_valid?(token)
    return false if remember_token.nil? || remember_created_at.nil?
    return false if remember_token != token
    return false if remember_created_at < REMEMBER_EXPIRATION.ago

    true
  end

  # API tokens for native clients (iOS). The plaintext token is shown once
  # at generation; only a SHA256 digest is stored, so a DB leak does not
  # expose usable credentials. Generating a new one rotates (invalidates
  # the previous token for the user).
  API_TOKEN_PREFIX = "gcae_"

  def generate_api_token!
    token = "#{API_TOKEN_PREFIX}#{SecureRandom.urlsafe_base64(32)}"
    update!(api_token_digest: self.class.hash_api_token(token))
    token
  end

  def clear_api_token!
    update!(api_token_digest: nil)
  end

  def self.authenticate_api_token(token)
    return nil if token.blank?

    find_by(api_token_digest: hash_api_token(token))
  end

  def self.hash_api_token(token)
    Digest::SHA256.hexdigest(token)
  end

  def unread_notifications
    notifications.unread.chronological
  end

  def unread_notification_count
    notifications.unread.count
  end
end