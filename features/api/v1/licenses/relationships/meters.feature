@ee @clickhouse
@api/v1
Feature: License meters relationship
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
    When I send a GET request to "/accounts/test1/licenses/$0/meters"
    Then the response status should be "403"

  Scenario: Admin retrieves the meters for a license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "policy"
    And the current account has 1 "license" for the first "policy"
    And the current account has 3 "meters"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And the current account has 1 "policy-entitlement" for the first "policy" and the second "entitlement"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/meters"
    Then the response status should be "200"
    And the response body should be an array with 2 "meters"

  Scenario: Admin retrieves an unused meter for a license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/meters/$0"
    Then the response status should be "200"
    And the response body should be a "meter" with the following meta:
      """
      { "count": 0, "consumed": 0, "remaining": null }
      """

  Scenario: Admin retrieves the usage of an incrementing meter for a license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 2 "licenses"
    And the current account has 1 limited "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And the current account has 3 "consumptions" for the first "license" and the first "meter"
    And the current account has 9 "consumptions" for the second "license" and the first "meter"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/meters/$0"
    Then the response status should be "200"
    And the response body should be a "meter" with the following meta:
      """
      { "count": 3, "consumed": 3, "remaining": 97 }
      """

  Scenario: Admin retrieves the usage of a decrementing meter for a license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 decrementing "meter"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And the current account has 3 "consumptions" for the first "license" and the first "meter"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/meters/$0"
    Then the response status should be "200"
    And the response body should be a "meter" with the following meta:
      """
      { "count": 97, "consumed": 3, "remaining": 97 }
      """

  Scenario: Admin retrieves the usage of a meter after consumption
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
            "attributes": { "amount": 42 },
            "relationships": {
              "meter": { "data": { "type": "meters", "id": "$meters[0]" } }
            }
          }
        ]
      }
      """
    And sidekiq processes all "consumption" jobs
    And I send a GET request to "/accounts/test1/licenses/$0/meters/$0"
    Then the response status should be "200"
    And the response body should be a "meter" with the following meta:
      """
      { "count": 42, "consumed": 42, "remaining": null }
      """

  Scenario: Admin attempts to retrieve a meter that is not attached to the license
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/meters/$0"
    Then the response status should be "404"

  Scenario: Admin attempts to retrieve the meters for a license of another account
    Given I am an admin of account "test2"
    And the current account is "test1"
    And the current account has 1 "license"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/meters"
    Then the response status should be "401"

  Scenario: License retrieves their meters
    Given the current account is "test1"
    And the current account has 1 "license"
    And the current account has 2 "meters"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$0/meters"
    Then the response status should be "200"
    And the response body should be an array with 1 "meter"

  Scenario: License attempts to retrieve the meters for another license
    Given the current account is "test1"
    And the current account has 2 "licenses"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/licenses/$1/meters"
    Then the response status should be "404"
