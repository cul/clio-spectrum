require 'ipaddr'
require 'resolv'

class User < ApplicationRecord
  include Cul::Omniauth::Users

  # cul_omniauth includes several options (:registerable, 
  # :recoverable, :rememberable, :trackable, :validatable, ...)
  # but we also want...
  devise :timeoutable

  serialize :affils, Array

  # cul_omniauth sets "devise :recoverable", and that requires
  # that the following user attributes be available.
  attr_accessor :reset_password_token, :reset_password_sent_at

  # # devise requires that a password getter and setter be defined
  # # instead of defining bogus methods below, just use this.
  # attr_accessor :password

  validates :uid, uniqueness: true, presence: true

  before_validation(:default_email, on: :create)
  # before_validation(:generate_password, on: :create)

  # Before first-time User record creation...
  before_create :set_personal_info_via_ldap

  # ...and again at every login.  Devise's :trackable module (enabled by
  # cul_omniauth) increments sign_in_count and saves the user on each
  # login, so this runs as part of that save.  Plain Rails callback, no override.
  before_update :set_personal_info_via_ldap, if: :will_save_change_to_sign_in_count?
  
  # ERROR "UNIQUE constraint failed" - need to figure this out
  # Every user-object instantiation...
  # after_initialize :set_personal_info_via_ldap
  

  def self.on_campus?(ip_addr)
    # check passed string against regexp from standard library
    return false unless ip_addr =~ Resolv::IPv4::Regex

    APP_CONFIG['COLUMBIA_IP_RANGES'].any? do |ir|
      IPAddr.new(ir) === ip_addr
    end
  end

  def has_role?(area, role, admin_okay = true)
    uid && uid.in?( Array(PERMISSIONS_CONFIG[area][role]) ) ||
      (admin_okay && self.admin?)
  end

  def has_affil(affil = nil)
    return false if affil.blank?
    return false unless affils
    affils.include?(affil)
  end

  def culstaff?
    # obsolete
    # return true if self.has_affil('CUL_culis')
    # the "CUL" affils are transitional...
    return true if self.has_affil('CUL_allstaff')
    # Let our partners in BC and TC use staff-only features
    return true if self.has_affil('CUL_bcpartners')
    return true if self.has_affil('CUL_tcpartners')
    # ...the new modern affils
    return true if self.has_affil('LIB_allstaff')
    return true if self.has_affil('LIB_bcpartners')
    return true if self.has_affil('LIB_hslpartners')
    return true if self.has_affil('LAW_library_libstaff')

    return false
  end

  # developers and sysadmins
  def admin?
    # Anyone in the cunix dpts-dev group is considered an admin
    return true if self.has_affil('CUL_dpts-dev')
    # But, we can also add extra unis as needed via permissions.yml
    uid.in?( Array(PERMISSIONS_CONFIG['site']['manage']) )
  end

  # application-level admin permissions
  def item_alerts_manager?
    return true if admin?
    item_alerts_managers = Array(APP_CONFIG['item_alerts_managers']) || []
    return item_alerts_managers.include? uid
  end

  def valet_admin?
    return true if admin?
    valet_admins = Array(APP_CONFIG['valet_admins']) || []
    return valet_admins.include? uid
  end

  def best_bets_admin?
    # NEXT-1584 - Best Best admins goes of app_config
    return true if admin?
    best_bets_admins = Array(APP_CONFIG['best_bets_admins']) || []
    return best_bets_admins.include? uid
  end

  def to_s
    email
  end

  def name
    [first_name, middle_name, last_name].reject(&:blank?).join(' ')
  end

  # Password methods required by Devise.
  def password
    Devise.friendly_token[0,20]
  end
  
  def password=(*val)
    # NOOP
  end

  private

  def default_email
    mail = "#{self.uid}@columbia.edu"
    self.email = mail
   end

  # def generate_password
  #   self.password = SecureRandom.base64(8)
  # end

  # Never raises - a slow or broken LDAP must not block login or user creation.
  # Only overwrites a field when LDAP returned a usable value for it.
  def set_personal_info_via_ldap
    # Can't proceed without a uid!
    return unless uid

    # This should use Resolv-Replace instead of DNS
    ldap_ip_address = Resolv.getaddress('ldap.columbia.edu')

    ldap = Net::LDAP.new(host: ldap_ip_address, port: 389, connect_timeout: 3)
    entry = ldap.search(base: 'o=Columbia University, c=US', filter: Net::LDAP::Filter.eq('uid', uid)) || []
    entry = entry.first
    return unless entry

    # LDAP attribute values are always arrays - take the first value.
    # (Calling .to_s on the array stored the literal string '["foo@columbia.edu"]')
    mail   = Array(entry[:mail]).first.to_s.strip
    first  = Array(entry[:givenname]).first.to_s.strip
    middle = Array(entry[:cumiddlename]).first.to_s.strip
    last   = Array(entry[:sn]).first.to_s.strip

    # Skip an address another user row already has (unique index on email)
    if mail.match?(/\A[^@\s]+@[^@\s]+\z/) && !User.where(email: mail).where.not(id: id).exists?
      self.email = mail
    end
    self.first_name = first[0, 40] if first.present?
    self.last_name  = last[0, 40]  if last.present?
    # A middle name can be removed in the ID system, so clear ours when it's
    # missing - but only if first and last came back (a complete entry).
    if middle.present?
      self.middle_name = middle[0, 40]
    elsif first.present? && last.present?
      self.middle_name = nil
    end
  rescue StandardError => e
    Rails.logger.warn "LDAP lookup failed for #{uid}: #{e.class}: #{e.message}"
  end
end
