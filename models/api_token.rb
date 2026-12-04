require 'digest'

class ApiToken < ActiveRecord::Base
  belongs_to :user

  def self.digest(raw_token)
    Digest::SHA256.hexdigest(raw_token)
  end
end
