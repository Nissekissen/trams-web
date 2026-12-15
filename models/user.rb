require 'net/http'
require 'json'
require 'digest'
require 'jwt'

class User < ActiveRecord::Base
  class GoogleEmailNotVerifiedError < StandardError; end
  class GoogleAccountAlreadyLinkedError < StandardError; end
  class AppleAccountAlreadyLinkedError < StandardError; end
  class AppleVerificationError < StandardError; end
  class AppleEmailMissingError < StandardError; end

  APPLE_ISSUER = 'https://appleid.apple.com'

  has_many :rides, dependent: :destroy
  has_many :api_tokens, dependent: :destroy

  has_secure_password

  before_destroy :revoke_apple_token

  validates :name, presence: { message: "kan inte vara tomt" }
  validates :email, presence: { message: "kan inte vara tomt" },
                    uniqueness: { message: "används redan av ett annat konto", case_sensitive: false },
                    format: { message: "har ett ogiltigt format", with: URI::MailTo::EMAIL_REGEXP }

  before_save { self.email = email.downcase }

  def self.ordered
    order(:name)
  end

  def ridden_tram_ids
    rides.distinct.pluck(:tram_id)
  end

  def self.validate_email(email)
    email =~ URI::MailTo::EMAIL_REGEXP
  end

  def generate_token
    token = SecureRandom.hex(32)
    api_tokens.create!(token_digest: ApiToken.digest(token))
    token
  end

  # Raises Google::Auth::IDTokens::VerificationError for a forged/expired/wrong-audience token.
  def self.verify_google_id_token(id_token)
    client_ids = [ENV.fetch('GOOGLE_CLIENT_ID'), ENV['GOOGLE_IOS_CLIENT_ID']].compact
    Google::Auth::IDTokens.verify_oidc(id_token, aud: client_ids)
  end

  # Verifies a Google ID token and finds, links, or creates the matching User.
  # Raises Google::Auth::IDTokens::VerificationError for a forged/expired/wrong-audience token.
  def self.from_google_id_token(id_token)
    payload = verify_google_id_token(id_token)
    raise GoogleEmailNotVerifiedError unless payload['email_verified']

    user = find_by(google_uid: payload['sub'])
    return user if user

    user = find_by(email: payload['email'])
    if user
      user.update!(google_uid: payload['sub'])
    else
      user = create!(
        email: payload['email'],
        name: payload['name'],
        google_uid: payload['sub'],
        password: SecureRandom.hex(32),
        password_set: false
      )
    end

    user
  end

  def self.link_google_id_token(id_token, user)
    payload = verify_google_id_token(id_token)


    raise GoogleEmailNotVerifiedError unless payload['email_verified']

    raise GoogleAccountAlreadyLinkedError if user.google_uid
    raise GoogleAccountAlreadyLinkedError if where(google_uid: payload['sub']).where.not(id: user.id).exists?

    user.update!(google_uid: payload['sub'])
    user
  end

  def self.apple_jwks(refresh: false)
    @apple_jwks = nil if refresh
    @apple_jwks ||= begin
      response = Net::HTTP.get_response(URI("#{APPLE_ISSUER}/auth/keys"))
      raise AppleVerificationError, 'Could not fetch Apple keys' unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    end
  end

  def self.verify_apple_id_token(id_token, raw_nonce)
    raise AppleVerificationError, 'Missing nonce' if raw_nonce.to_s.empty?

    payload, _header = JWT.decode(
      id_token, nil, true,
      algorithms: ['RS256'],
      jwks: ->(options) { apple_jwks(refresh: options[:invalidate]) },
      iss: APPLE_ISSUER, verify_iss: true,
      aud: [ENV.fetch('APPLE_BUNDLE_ID'), ENV['APPLE_SERVICE_ID']].compact, verify_aud: true,
      required_claims: %w[exp sub nonce]
    )
    raise AppleVerificationError, 'Wrong nonce' unless payload['nonce'] ==
      Digest::SHA256.hexdigest(raw_nonce.to_s)

    payload
  rescue JWT::DecodeError => e
    raise AppleVerificationError, e.message
  end

  def self.from_apple_id_token(id_token, raw_nonce, name: nil, authorization_code: nil, redirect_uri: nil)
    payload = verify_apple_id_token(id_token, raw_nonce)

    user = find_by(apple_uid: payload['sub']) || link_or_create_from_apple(payload, name)
    user.store_apple_refresh_token(authorization_code, payload['aud'], redirect_uri) if authorization_code.present?
    user
  end

  # Links Apple to an existing, signed-in user by Apple's stable `sub`. Unlike sign-in this never
  # looks at the email: with "Hide My Email" it's a relay address that won't match the account's.
  def self.link_apple_id_token(id_token, raw_nonce, user, authorization_code: nil, redirect_uri: nil)
    payload = verify_apple_id_token(id_token, raw_nonce)

    raise AppleAccountAlreadyLinkedError if user.apple_uid
    raise AppleAccountAlreadyLinkedError if where(apple_uid: payload['sub']).where.not(id: user.id).exists?

    user.update!(apple_uid: payload['sub'])
    user.store_apple_refresh_token(authorization_code, payload['aud'], redirect_uri) if authorization_code.present?
    user
  end

  def self.link_or_create_from_apple(payload, name)
    email = payload['email']&.downcase
    verified = payload['email_verified'].to_s == 'true'
    raise AppleEmailMissingError unless email && verified

    user = find_by(email: email)
    if user
      user.update!(apple_uid: payload['sub'])
      user
    else
      create!(
        email: email,
        name: name.presence || 'guest',
        apple_uid: payload['sub'],
        password: SecureRandom.hex(32),
        password_set: false
      )
    end
  end

  def store_apple_refresh_token(code, client_id, redirect_uri = nil)
    token = AppleAuth.exchange_code(code, client_id, redirect_uri: redirect_uri)
    update!(apple_refresh_token: token, apple_client_id: client_id)
  rescue StandardError => e
    warn "Apple code exchange failed for user #{id}: #{e.message}"
  end

  def to_api_hash

    {
      id: id,
      name: name,
      email: email,
      riddenTramIds: ridden_tram_ids,
      googleLinked: google_uid.present?,
      appleLinked: apple_uid.present?,
      passwordSet: password_set,
      stats: stats
    }
  end

  def stats
    week_start = Ride.today - ((Ride.today.wday - 1) % 7)

    {
      rideCount: rides.count,
      riddenLineCount: rides.distinct.count(:line),
      riddenTramCount: rides.distinct.count(:tram_id),
      totalTramCount: Tram.count,
      ridesThisWeek: rides.where('ridden_on >= ?', week_start).count
    }
  end

  def detailed_stats
    ridden_by_tram_id = rides.joins(tram: :model).group('models.id').distinct.count(:tram_id)
    total_by_tram_id  = Tram.group(:model_id).count

    ride_dates = rides.pluck(:ridden_on)
    counts_by_month = ride_dates.group_by(&:beginning_of_month).transform_values(&:size)

    months = (0..11).map { |i| Date.today.beginning_of_month << i }.reverse
    months = months.map { |month| { month: month, rides: counts_by_month.fetch(month, 0) } }

    counts = rides.group(:line).count

    top_line = counts.max_by { |_, rides_count| rides_count }
                     &.then { |line, rides_count| { line: line, rides: rides_count } }

    last_ride_record = rides.includes(:tram).order(ridden_on: :desc, created_at: :desc).first
    last_ride = last_ride_record && {
      date: last_ride_record.ridden_on,
      line: last_ride_record.line,
      tram_number: last_ride_record.tram.number
    }

    {
      since: rides.minimum(:ridden_on),
      total_rides: rides.count,
      lines: Ride::LINES.each_with_object({}) do |line, hash|
        hash[line] = { rides: counts.fetch(line, 0) }
      end,
      models: Model.order(:name).map do |model|
        {
          name: model.name,
          ridden: ridden_by_tram_id.fetch(model.id, 0),
          total: total_by_tram_id.fetch(model.id, 0)
        }
      end,
      monthly: months,
      highlights: {
        top_line: top_line,
        longest_streak: longest_ride_streak(ride_dates),
        last_ride: last_ride
      }
    }
  end

  # Consecutive days with at least one ride, counting back from today. A streak
  # that ended yesterday is still alive, since today's ride can extend it;
  # active_today tells the two apart.
  def current_streak(today = Ride.today)
    ride_days = rides.distinct.pluck(:ridden_on).to_set
    active_today = ride_days.include?(today)

    day = active_today ? today : today - 1
    days = 0
    while ride_days.include?(day)
      days += 1
      day -= 1
    end

    { days: days, active_today: active_today }
  end

  private

  # Longest run of consecutive calendar days with at least one ride, any line.
  def longest_ride_streak(ride_dates)
    days = ride_dates.uniq.sort
    return nil if days.empty?

    streaks = []
    streak_start = streak_end = days.first

    days.each_cons(2) do |previous_day, day|
      if day == previous_day + 1
        streak_end = day
      else
        streaks << [streak_start, streak_end]
        streak_start = streak_end = day
      end
    end
    streaks << [streak_start, streak_end]

    best_start, best_end = streaks.max_by { |start_day, end_day| end_day - start_day }
    { days: (best_end - best_start).to_i + 1, from: best_start, to: best_end }
  end

  def revoke_apple_token
    return if apple_refresh_token.blank?

    AppleAuth.revoke(apple_refresh_token, apple_client_id)
  rescue StandardError => e
    warn "Apple token revocation failed for user #{id}: #{e.message}"
  end

end
