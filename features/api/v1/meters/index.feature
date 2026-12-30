@ee @clickhouse
@api/v1
Feature: List meters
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
    When I send a GET request to "/accounts/test1/meters"
    Then the response status should be "403"

  Scenario: Admin retrieves all meters for their account
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 3 "meters"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters"
    Then the response status should be "200"
    And the response body should be an array with 3 "meters"

  Scenario: Admin retrieves a paginated list of meters
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 5 "meters"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters?page[number]=2&page[size]=2"
    Then the response status should be "200"
    And the response body should be an array with 2 "meters"

  Scenario: Admin retrieves the meter for an entitlement
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 3 "meters"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters?entitlement=$entitlements[0]"
    Then the response status should be "200"
    And the response body should be an array with 1 "meter"

  Scenario: Admin attempts to retrieve all meters for another account
    Given I am an admin of account "test2"
    And the current account is "test1"
    And the current account has 3 "meters"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters"
    Then the response status should be "401"

  Scenario: Product retrieves all meters for their account
    Given the current account is "test1"
    And the current account has 1 "product"
    And the current account has 3 "meters"
    And I am a product of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters"
    Then the response status should be "200"
    And the response body should be an array with 3 "meters"

  Scenario: License retrieves the meters for their entitlements
    Given the current account is "test1"
    And the current account has 1 "license"
    And the current account has 3 "meters"
    And the current account has 1 "license-entitlement" for the first "license" and the first "entitlement"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters"
    Then the response status should be "200"
    And the response body should be an array with 1 "meter"
