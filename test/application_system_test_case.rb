require "test_helper"

# Workaround for Chrome 158+ rejecting wildcard origin '*' in CDP Storage.clearDataForOrigin
# (see https://github.com/teamcapybara/capybara/issues/2865)
module CapybaraChromeResetPatch
  def reset!
    return unless @browser

    switch_to_window(window_handles.first)
    window_handles.slice(1..).each { |win| close_window(win) }
    return super if chromedriver_version < 73

    origin = nil
    timer = Capybara::Helpers.timer(expire_in: 10)
    begin
      origin = current_http_origin
      clear_storage
      @browser.navigate.to("about:blank")
      wait_for_empty_page(timer)
    rescue *unhandled_alert_errors
      accept_unhandled_reset_alert
      retry
    end

    delete_all_cookies
    execute_cdp("Storage.clearDataForOrigin", origin: origin, storageTypes: storage_types_to_clear) if origin
  end

  private

  def current_http_origin
    uri = URI.parse(current_url)
    return unless uri.scheme&.start_with?("http") && uri.host.present?

    port_part = uri.port && uri.port != uri.default_port ? ":#{uri.port}" : ""
    "#{uri.scheme}://#{uri.host}#{port_part}"
  rescue URI::InvalidURIError
    nil
  end
end

Capybara::Selenium::Driver::ChromeDriver.prepend(CapybaraChromeResetPatch)

class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [ 1400, 1400 ]

  def sign_in_as(user, password: "Password123")
    visit login_path

    if user.landlord?
      find("[data-role-selector-value='landlord']", wait: 5).click
    else
      find("[data-role-selector-value='tenant']", wait: 5).click
    end

    fill_in "user[tel]", with: user.tel
    fill_in "user[password]", with: password

    find("button[type='submit']").click
    assert_no_current_path login_path, wait: 5
  end
end
