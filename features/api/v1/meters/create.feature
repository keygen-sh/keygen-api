@ee @clickhouse
@api/v1
Feature: Create meters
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
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters"
    Then the response status should be "403"

  Scenario: Admin creates a meter for an entitlement
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "webhook-endpoint"
    And the current account has 1 "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters" with the following:
      """
      {
        "data": {
          "type": "meters",
          "relationships": {
            "entitlement": {
              "data": { "type": "entitlements", "id": "$entitlements[0]" }
            }
          }
        }
      }
      """
    Then the response status should be "201"
    And the response body should be a "meter" with the following attributes:
      """
      {
        "consumptionStrategy": "INCREMENT",
        "overageStrategy": "NO_OVERAGE",
        "limit": null
      }
      """
    And the response body should be a "meter" with the following relationships:
      """
      {
        "entitlement": {
          "links": { "related": "/v1/accounts/$account/entitlements/$entitlements[0]" },
          "data": { "type": "entitlements", "id": "$entitlements[0]" }
        }
      }
      """
    And the response body should be a "meter" with no meta
    And the current account should have 1 "meter"
    And sidekiq should have 1 "webhook" job
    And sidekiq should have 1 "event-log" job
    And sidekiq should have 1 "request-log" job

  Scenario: Admin creates a decrementing meter that allows overage
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters" with the following:
      """
      {
        "data": {
          "type": "meters",
          "attributes": {
            "consumptionStrategy": "DECREMENT",
            "overageStrategy": "ALWAYS_ALLOW_OVERAGE",
            "limit": 1000
          },
          "relationships": {
            "entitlement": {
              "data": { "type": "entitlements", "id": "$entitlements[0]" }
            }
          }
        }
      }
      """
    Then the response status should be "201"
    And the response body should be a "meter" with the following attributes:
      """
      {
        "consumptionStrategy": "DECREMENT",
        "overageStrategy": "ALWAYS_ALLOW_OVERAGE",
        "limit": 1000
      }
      """

  Scenario: Admin attempts to create a decrementing meter without a limit
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters" with the following:
      """
      {
        "data": {
          "type": "meters",
          "attributes": {
            "consumptionStrategy": "DECREMENT"
          },
          "relationships": {
            "entitlement": {
              "data": { "type": "entitlements", "id": "$entitlements[0]" }
            }
          }
        }
      }
      """
    Then the response status should be "422"
    And the first error should have the following properties:
      """
      {
        "title": "Unprocessable resource",
        "detail": "is required for a decrementing meter",
        "source": {
          "pointer": "/data/attributes/limit"
        }
      }
      """
    And the current account should have 0 "meters"

  Scenario: Admin attempts to create a meter with an unsupported consumption strategy
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters" with the following:
      """
      {
        "data": {
          "type": "meters",
          "attributes": {
            "consumptionStrategy": "MULTIPLY"
          },
          "relationships": {
            "entitlement": {
              "data": { "type": "entitlements", "id": "$entitlements[0]" }
            }
          }
        }
      }
      """
    Then the response status should be "422"
    And the first error should have the following properties:
      """
      {
        "title": "Unprocessable resource",
        "detail": "unsupported consumption strategy",
        "source": {
          "pointer": "/data/attributes/consumptionStrategy"
        }
      }
      """

  Scenario: Admin attempts to create a second meter for an entitlement
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "entitlement"
    And the current account has 1 "meter" for the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters" with the following:
      """
      {
        "data": {
          "type": "meters",
          "relationships": {
            "entitlement": {
              "data": { "type": "entitlements", "id": "$entitlements[0]" }
            }
          }
        }
      }
      """
    Then the response status should be "422"
    And the current account should have 1 "meter"

  Scenario: Admin attempts to create a meter without an entitlement
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters" with the following:
      """
      {
        "data": {
          "type": "meters",
          "attributes": {
            "limit": 10
          }
        }
      }
      """
    Then the response status should be "400"

  Scenario: Admin attempts to create a meter for another account
    Given I am an admin of account "test2"
    And the current account is "test1"
    And the current account has 1 "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters" with the following:
      """
      {
        "data": {
          "type": "meters",
          "relationships": {
            "entitlement": {
              "data": { "type": "entitlements", "id": "$entitlements[0]" }
            }
          }
        }
      }
      """
    Then the response status should be "401"

  Scenario: Product attempts to create a meter
    Given the current account is "test1"
    And the current account has 1 "product"
    And the current account has 1 "entitlement"
    And I am a product of account "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters" with the following:
      """
      {
        "data": {
          "type": "meters",
          "relationships": {
            "entitlement": {
              "data": { "type": "entitlements", "id": "$entitlements[0]" }
            }
          }
        }
      }
      """
    Then the response status should be "403"

  Scenario: License attempts to create a meter
    Given the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "entitlement"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/meters" with the following:
      """
      {
        "data": {
          "type": "meters",
          "relationships": {
            "entitlement": {
              "data": { "type": "entitlements", "id": "$entitlements[0]" }
            }
          }
        }
      }
      """
    Then the response status should be "403"
