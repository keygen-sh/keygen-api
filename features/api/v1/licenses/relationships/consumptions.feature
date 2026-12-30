@ee @clickhouse
@api/v1
Feature: License consumptions relationship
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
    And the current account has 1 "license"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/consumptions"
    Then the response status should be "403"

  # Consumption
  Scenario: Admin consumes a meter for a license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "webhook-endpoint"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 5 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          },
          {
            "type": "consumptions",
            "attributes": { "amount": 10 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "202"
    And the response body should be an array with 2 "consumptions"
    And the response body should be an array with 1 "consumption" with the following attributes:
      """
      { "amount": 5 }
      """
    And the response body should be an array with 1 "consumption" with the following attributes:
      """
      { "amount": 10 }
      """
    And the response body should be an array with 2 "consumptions" with the following relationships:
      """
      {
        "license": {
          "links": { "related": "/v1/accounts/$account/licenses/$licenses[0]" },
          "data": { "type": "licenses", "id": "$licenses[0]" }
        },
        "meter": {
          "links": { "related": "/v1/accounts/$account/meters/$meters[0]" },
          "data": { "type": "meters", "id": "$meters[0]" }
        }
      }
      """
    And the current account should have 0 "consumptions"
    And sidekiq should have 2 "consumption" jobs
    And sidekiq should have 0 "webhook" jobs
    And sidekiq should have 0 "event-log" jobs
    And sidekiq should have 1 "request-log" job
    When sidekiq processes all "consumption" jobs
    Then the current account should have 2 "consumptions"

  Scenario: Admin consumes a meter attached through a policy
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "policy"
    And the current account has 1 "license" for the first "policy"
    And the current account has 1 "meter"
    And the current account has 1 "policy-entitlement" for the first "policy" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "202"
    And the response body should be an array with 1 "consumption" with the following attributes:
      """
      { "amount": 1 }
      """
    And sidekiq should have 1 "consumption" job

  Scenario: Admin consumes multiple meters for a license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 2 "meters"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And the current account has 1 "license-entitlement" for the first "license" and the second "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 3 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          },
          {
            "type": "consumptions",
            "attributes": { "amount": 4 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[1]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "202"
    And the response body should be an array with 2 "consumptions"
    When sidekiq processes all "consumption" jobs
    Then the current account should have 2 "consumptions"

  Scenario: Admin attempts to consume a meter that is not attached to the license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 2 "meters"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          },
          {
            "type": "consumptions",
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[1]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "422"
    And the first error should have the following properties:
      """
      {
        "title": "Unprocessable entity",
        "detail": "meter '$meters[1]' is not attached to the license",
        "code": "METER_NOT_FOUND",
        "source": {
          "pointer": "/data/1/relationships/meter"
        }
      }
      """
    And sidekiq should have 0 "consumption" jobs

  Scenario: Admin attempts to consume a meter with an invalid amount
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 0 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "400"
    And the first error should have the following properties:
      """
      {
        "title": "Bad request",
        "detail": "is invalid",
        "source": {
          "pointer": "/data/0/attributes/amount"
        }
      }
      """
    And sidekiq should have 0 "consumption" jobs

  Scenario: Admin attempts to consume a meter with a negative amount
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": -5 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "400"
    And sidekiq should have 0 "consumption" jobs

  Scenario: Admin attempts to consume a meter with an amount that is too large
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 2147483648 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "400"
    And the first error should have the following properties:
      """
      {
        "title": "Bad request",
        "detail": "is invalid",
        "source": {
          "pointer": "/data/0/attributes/amount"
        }
      }
      """
    And sidekiq should have 0 "consumption" jobs

  Scenario: Admin attempts to consume without any consumptions
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      { "data": [] }
      """
    Then the response status should be "400"

  Scenario: Admin attempts to consume without a meter
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          { "type": "consumptions", "attributes": { "amount": 1 } }
        ]
      }
      """
    Then the response status should be "400"

  # Limits
  Scenario: Admin consumes a limited meter up to its limit
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 limited "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 100 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "202"
    And sidekiq should have 1 "consumption" job

  Scenario: Admin attempts to consume a limited meter over its limit
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 limited "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And the current account has 95 "consumptions" for the first "license" and the first "meter"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 6 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "422"
    And the first error should have the following properties:
      """
      {
        "title": "Unprocessable entity",
        "detail": "meter '$meters[0]' limit has been exceeded",
        "code": "METER_LIMIT_EXCEEDED",
        "source": {
          "pointer": "/data/0/attributes/amount"
        }
      }
      """
    And sidekiq should have 0 "consumption" jobs
    And the current account should have 95 "consumptions"

  Scenario: Admin consumes the remainder of a limited meter
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 limited "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And the current account has 95 "consumptions" for the first "license" and the first "meter"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 5 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "202"
    And sidekiq should have 1 "consumption" job

  Scenario: Admin consumes a limited meter over its limit when overage is allowed
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 limited+allow_overage "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 500 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "202"
    And sidekiq should have 1 "consumption" job

  Scenario: Admin attempts to exceed the limit of a meter with queued consumptions
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 limited "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 60 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "202"
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 41 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "422"
    And sidekiq should have 1 "consumption" job
    When I send a GET request to "/accounts/test1/licenses/$0/meters/$0"
    Then the response status should be "200"
    And the response body should be a "meter" with the following meta:
      """
      { "count": 60, "consumed": 60, "remaining": 40 }
      """

  Scenario: Admin attempts to consume a meter that is locked by another request
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 limited "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And the current account has 1 "meter-counter" for the first "license" and the first "meter"
    And the first "meter-counter" is locked by another request
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "attributes": { "amount": 1 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "429"
    And the response should contain the following headers:
      """
      { "Retry-After": "1" }
      """
    And the first error should have the following properties:
      """
      {
        "title": "Too many requests",
        "detail": "meter is being consumed by too many concurrent requests (retry, or consume in bulk)",
        "code": "METER_CONTENTION"
      }
      """
    And sidekiq should have 0 "consumption" jobs

  # Permissions
  Scenario: Admin attempts to consume a meter for a license of another account
    Given I am an admin of account "test2"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "401"
    And sidekiq should have 0 "consumption" jobs

  Scenario: License consumes their own meter
    Given the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "202"
    And sidekiq should have 1 "consumption" job

  Scenario: License attempts to consume a meter for another license
    Given the current account is "test1"
    And the current account has 2 "licenses"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the second "license" and the first "entitlement"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$1/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "404"
    And sidekiq should have 0 "consumption" jobs

  Scenario: Product consumes a meter for their license
    Given the current account is "test1"
    And the current account has 1 "product"
    And the current account has 1 "policy" for the first "product"
    And the current account has 1 "license" for the first "policy"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I am a product of account "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "202"
    And sidekiq should have 1 "consumption" job

  Scenario: Anonymous attempts to consume a meter
    Given the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    When I send a POST request to "/accounts/test1/licenses/$0/consumptions" with the following:
      """
      {
        "data": [
          {
            "type": "consumptions",
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    Then the response status should be "401"
    And sidekiq should have 0 "consumption" jobs

  # Retrieval
  Scenario: Admin retrieves the consumptions for a license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 2 "licenses"
    And the current account has 1 "meter"
    And the current account has 3 "consumptions" for the first "license" and the first "meter"
    And the current account has 2 "consumptions" for the second "license" and the first "meter"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/consumptions"
    Then the response status should be "200"
    And the response body should be an array with 3 "consumptions"

  Scenario: Admin retrieves a paginated list of consumptions for a license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 5 "consumptions" for the first "license" and the first "meter"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/consumptions?page[size]=2&page[number]=1"
    Then the response status should be "200"
    And the response body should be an array with 2 "consumptions"

  Scenario: Admin retrieves the consumptions for a license filtered by meter
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 2 "meters"
    And the current account has 3 "consumptions" for the first "license" and the first "meter"
    And the current account has 1 "consumption" for the first "license" and the second "meter"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/consumptions?meter=$meters[1]"
    Then the response status should be "200"
    And the response body should be an array with 1 "consumption"

  Scenario: License retrieves their consumptions
    Given the current account is "test1"
    And the current account has 2 "licenses"
    And the current account has 1 "meter"
    And the current account has 3 "consumptions" for the first "license" and the first "meter"
    And the current account has 2 "consumptions" for the second "license" and the first "meter"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/consumptions"
    Then the response status should be "200"
    And the response body should be an array with 3 "consumptions"

  Scenario: License attempts to retrieve the consumptions for another license
    Given the current account is "test1"
    And the current account has 2 "licenses"
    And the current account has 1 "meter"
    And the current account has 2 "consumptions" for the second "license" and the first "meter"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$1/consumptions"
    Then the response status should be "404"
