@ee @clickhouse
@api/v1
Feature: Update meter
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
    When I send a PATCH request to "/accounts/test1/meters/$0"
    Then the response status should be "403"

  Scenario: Admin updates a meter for their account
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "webhook-endpoint"
    And the current account has 1 "meter"
    And I use an authentication token
    When I send a PATCH request to "/accounts/test1/meters/$0" with the following:
      """
      {
        "data": {
          "type": "meters",
          "attributes": {
            "overageStrategy": "ALWAYS_ALLOW_OVERAGE",
            "limit": 500
          }
        }
      }
      """
    Then the response status should be "200"
    And the response body should be a "meter" with the following attributes:
      """
      {
        "consumptionStrategy": "INCREMENT",
        "overageStrategy": "ALWAYS_ALLOW_OVERAGE",
        "limit": 500
      }
      """
    And sidekiq should have 1 "webhook" job
    And sidekiq should have 1 "event-log" job
    And sidekiq should have 1 "request-log" job

  Scenario: Admin removes the limit from a meter
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 limited "meter"
    And I use an authentication token
    When I send a PATCH request to "/accounts/test1/meters/$0" with the following:
      """
      {
        "data": {
          "type": "meters",
          "attributes": {
            "limit": null
          }
        }
      }
      """
    Then the response status should be "200"
    And the response body should be a "meter" with a nil limit

  Scenario: Admin attempts to remove the limit from a decrementing meter
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 decrementing "meter"
    And I use an authentication token
    When I send a PATCH request to "/accounts/test1/meters/$0" with the following:
      """
      {
        "data": {
          "type": "meters",
          "attributes": {
            "limit": null
          }
        }
      }
      """
    Then the response status should be "422"

  Scenario: Admin attempts to change the entitlement of a meter
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "meter"
    And the current account has 1 "entitlement"
    And I use an authentication token
    When I send a PATCH request to "/accounts/test1/meters/$0" with the following:
      """
      {
        "data": {
          "type": "meters",
          "relationships": {
            "entitlement": {
              "data": { "type": "entitlements", "id": "$entitlements[1]" }
            }
          }
        }
      }
      """
    Then the response status should be "400"

  Scenario: Product attempts to update a meter
    Given the current account is "test1"
    And the current account has 1 "product"
    And the current account has 1 "meter"
    And I am a product of account "test1"
    And I use an authentication token
    When I send a PATCH request to "/accounts/test1/meters/$0" with the following:
      """
      {
        "data": {
          "type": "meters",
          "attributes": {
            "limit": 500
          }
        }
      }
      """
    Then the response status should be "403"
