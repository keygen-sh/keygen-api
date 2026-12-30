@ee @clickhouse
@api/v1
Feature: Delete meter
  Background:
    Given the following "accounts" exist:
      | Name    | Slug  |
      | Test 1  | test1 |
      | Test 2  | test2 |
    And I send and accept JSON

  Scenario: Endpoint should be inaccessible when account is disabled
    Given the account "test1" is canceled
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "meter"
    And I use an authentication token
    When I send a DELETE request to "/accounts/test1/meters/$0"
    Then the response status should be "403"

  Scenario: Admin deletes a meter for their account
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "webhook-endpoint"
    And the current account has 3 "meters"
    And I use an authentication token
    When I send a DELETE request to "/accounts/test1/meters/$0"
    Then the response status should be "204"
    And the current account should have 2 "meters"
    And the current account should have 3 "entitlements"
    And sidekiq should have 1 "webhook" job
    And sidekiq should have 1 "event-log" job
    And sidekiq should have 1 "request-log" job

  Scenario: Admin attempts to delete a meter for another account
    Given I am an admin of account "test2"
    And the current account is "test1"
    And the current account has 3 "meters"
    And I use an authentication token
    When I send a DELETE request to "/accounts/test1/meters/$0"
    Then the response status should be "401"
    And the current account should have 3 "meters"

  Scenario: License attempts to delete a meter they are entitled to
    Given the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a DELETE request to "/accounts/test1/meters/$0"
    Then the response status should be "403"
    And the current account should have 1 "meter"
