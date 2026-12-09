@ee @clickhouse
@api/v1
Feature: Show meter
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
    When I send a GET request to "/accounts/test1/meters/$0"
    Then the response status should be "403"

  Scenario: Admin retrieves a meter for their account
    Given I am an admin of account "test1"
    And the current account is "test1"
    And the current account has 3 "meters"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters/$0"
    Then the response status should be "200"
    And the response body should be a "meter"
    And the response body should be a "meter" with no meta

  Scenario: Admin attempts to retrieve a meter that does not exist
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters/b3a1d6a8-7b8f-4f0c-9d8e-5d6c1f0a2b3c"
    Then the response status should be "404"

  Scenario: Admin attempts to retrieve a meter for another account
    Given I am an admin of account "test2"
    And the current account is "test1"
    And the current account has 3 "meters"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters/$0"
    Then the response status should be "401"

  Scenario: License attempts to retrieve a meter they are not entitled to
    Given the current account is "test1"
    And the current account has 1 "license"
    And the current account has 1 "meter"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/meters/$0"
    Then the response status should be "404"
