@api/priv
Feature: Account public keys
  Background:
    Given the following "accounts" exist:
      | Name    | Slug  |
      | Test 1  | test1 |
      | Test 2  | test2 |
    And I send and accept JSON

  Scenario: Endpoint should be accessible when account is disabled
    Given the account "test1" is canceled
    And I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "200"

  Scenario: Admin lists their account's public keys
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "200"
    And the response should contain a valid signature header for "test1"
    And the response body should be an array of 3 "public-keys"
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "ed25519", "key": "$~accounts[0].ed25519_public_key" }
      """
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "rsa-2048", "key": "$~accounts[0].public_key" }
      """
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "ecdsa-p256", "key": "$~accounts[0].ecdsa_public_key" }
      """
    And sidekiq should have 0 "request-log" jobs

  Scenario: Admin lists their account's public keys (with opt-in key pairs)
    Given the account "test1" has an "ecdsa-p384" key pair
    And the account "test1" has an "ml-dsa-87" key pair
    And I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "200"
    And the response body should be an array of 5 "public-keys"
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "ecdsa-p384", "key": "$~accounts[0].ecdsa_p384_public_key" }
      """
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "ml-dsa-87", "key": "$~accounts[0].ml_dsa_public_key" }
      """

  Scenario: Admin lists their account's public keys (with some opt-in key pairs)
    Given the account "test1" has an "ml-dsa-87" key pair
    And I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "200"
    And the response body should be an array of 4 "public-keys"
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "ml-dsa-87", "key": "$~accounts[0].ml_dsa_public_key" }
      """
    And the response body should be an array of 0 "public-key" with the following attributes:
      """
      { "algorithm": "ecdsa-p384" }
      """

  Scenario: Admin retrieves their account's ed25519 public key
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys/ed25519"
    Then the response status should be "200"
    And the response should contain a valid signature header for "test1"
    And the response body should be a "public-key" with the following attributes:
      """
      { "algorithm": "ed25519", "key": "$~accounts[0].ed25519_public_key" }
      """
    And the response body should be a "public-key" with the following relationships:
      """
      {
        "account": {
          "links": { "related": "/v1/accounts/$accounts[0]" },
          "data": { "type": "accounts", "id": "$accounts[0]" }
        }
      }
      """

  Scenario: Admin retrieves their account's ml-dsa-87 public key
    Given the account "test1" has an "ml-dsa-87" key pair
    And I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys/ml-dsa-87"
    Then the response status should be "200"
    And the response body should be a "public-key" with the following attributes:
      """
      { "algorithm": "ml-dsa-87", "key": "$~accounts[0].ml_dsa_public_key" }
      """

  Scenario: Admin retrieves their account's ml-dsa-87 public key (no key pair)
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys/ml-dsa-87"
    Then the response status should be "404"

  Scenario: Admin retrieves an invalid public key
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys/dsa"
    Then the response status should be "404"

  Scenario: Admin lists another account's public keys
    Given I am an admin of account "test2"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "401"

  Scenario: Admin retrieves another account's public key
    Given I am an admin of account "test2"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys/ed25519"
    Then the response status should be "401"

  Scenario: Developer lists their account's public keys
    Given the current account is "test1"
    And the current account has 1 "developer"
    And I am a developer of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "200"
    And the response body should be an array of 3 "public-keys"

  Scenario: Read-only lists their account's public keys
    Given the current account is "test1"
    And the current account has 1 "read-only"
    And I am a read only of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "200"
    And the response body should be an array of 3 "public-keys"

  Scenario: Sales agent lists their account's public keys
    Given the current account is "test1"
    And the current account has 1 "sales-agent"
    And I am a sales agent of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "403"

  Scenario: Support agent lists their account's public keys
    Given the current account is "test1"
    And the current account has 1 "support-agent"
    And I am a support agent of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "403"

  Scenario: Product lists their account's public keys
    Given the current account is "test1"
    And the current account has 1 "product"
    And I am a product of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "403"

  @ee
  Scenario: Environment lists their account's public keys (isolated)
    Given the current account is "test1"
    And the current account has 1 isolated "environment"
    And I am an environment of account "test1"
    And I use an authentication token
    And I send the following headers:
      """
      { "Keygen-Environment": "isolated" }
      """
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "403"

  Scenario: License lists their account's public keys (default permission)
    Given the current account is "test1"
    And the current account has 1 "license"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "403"

  Scenario: License lists their account's public keys (has permission)
    Given the current account is "test1"
    And the current account has 1 "license"
    And the last "license" has the following permissions:
      """
      ["account.read"]
      """
    And I am a license of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "403"

  Scenario: User retrieves their account's public key (default permission)
    Given the current account is "test1"
    And the current account has 1 "user"
    And I am a user of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys/ed25519"
    Then the response status should be "403"

  Scenario: User retrieves their account's public key (has permission)
    Given the current account is "test1"
    And the current account has 1 "user"
    And the last "user" has the following permissions:
      """
      ["account.read"]
      """
    And I am a user of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys/ed25519"
    Then the response status should be "403"

  Scenario: Anonymous lists an account's public keys
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "401"

  Scenario: Admin generates an ml-dsa-87 key pair for their account
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ml-dsa-87"
          }
        }
      }
      """
    Then the response status should be "201"
    And the response should contain a valid signature header for "test1"
    And the response body should be a "public-key" with the following attributes:
      """
      { "algorithm": "ml-dsa-87", "key": "$~accounts[0].ml_dsa_public_key" }
      """
    And the response body should be a "public-key" with the following relationships:
      """
      {
        "account": {
          "links": { "related": "/v1/accounts/$accounts[0]" },
          "data": { "type": "accounts", "id": "$accounts[0]" }
        }
      }
      """
    And the account "test1" should have an "ml-dsa-87" key pair
    And the account "test1" should not have an "ecdsa-p384" key pair
    And sidekiq should have 0 "request-log" jobs

  Scenario: Admin generates an ecdsa-p384 key pair for their account
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ecdsa-p384"
          }
        }
      }
      """
    Then the response status should be "201"
    And the response body should be a "public-key" with the following attributes:
      """
      { "algorithm": "ecdsa-p384", "key": "$~accounts[0].ecdsa_p384_public_key" }
      """
    And the account "test1" should have an "ecdsa-p384" key pair
    And the account "test1" should not have an "ml-dsa-87" key pair

  Scenario: Admin generates a key pair that already exists for their account
    Given the account "test1" has an "ml-dsa-87" key pair
    And I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ml-dsa-87"
          }
        }
      }
      """
    Then the response status should be "422"
    And the first error should have the following properties:
      """
      {
        "title": "Unprocessable resource",
        "detail": "already exists",
        "code": "ALGORITHM_TAKEN",
        "source": {
          "pointer": "/data/attributes/algorithm"
        }
      }
      """
    And the account "test1" should have the same "ml-dsa-87" key pair

  Scenario: Admin generates a legacy key pair for their account
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ed25519"
          }
        }
      }
      """
    Then the response status should be "422"
    And the first error should have the following properties:
      """
      {
        "title": "Unprocessable resource",
        "detail": "unsupported algorithm",
        "code": "ALGORITHM_NOT_ALLOWED",
        "source": {
          "pointer": "/data/attributes/algorithm"
        }
      }
      """

  Scenario: Admin generates an invalid key pair for their account
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "dsa"
          }
        }
      }
      """
    Then the response status should be "422"
    And the first error should have the following properties:
      """
      {
        "title": "Unprocessable resource",
        "detail": "unsupported algorithm",
        "code": "ALGORITHM_NOT_ALLOWED"
      }
      """

  Scenario: Admin generates a key pair for another account
    Given I am an admin of account "test2"
    And the current account is "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ml-dsa-87"
          }
        }
      }
      """
    Then the response status should be "401"
    And the account "test1" should not have an "ml-dsa-87" key pair

  Scenario: Developer generates a key pair for their account
    Given the current account is "test1"
    And the current account has 1 "developer"
    And I am a developer of account "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ml-dsa-87"
          }
        }
      }
      """
    Then the response status should be "201"
    And the account "test1" should have an "ml-dsa-87" key pair

  Scenario: Read-only generates a key pair for their account
    Given the current account is "test1"
    And the current account has 1 "read-only"
    And I am a read only of account "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ml-dsa-87"
          }
        }
      }
      """
    Then the response status should be "403"
    And the account "test1" should not have an "ml-dsa-87" key pair

  Scenario: Product generates a key pair for their account
    Given the current account is "test1"
    And the current account has 1 "product"
    And I am a product of account "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ml-dsa-87"
          }
        }
      }
      """
    Then the response status should be "403"
    And the account "test1" should not have an "ml-dsa-87" key pair

  @ee
  Scenario: Environment generates a key pair for their account (isolated)
    Given the current account is "test1"
    And the current account has 1 isolated "environment"
    And I am an environment of account "test1"
    And I use an authentication token
    And I send the following headers:
      """
      { "Keygen-Environment": "isolated" }
      """
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ml-dsa-87"
          }
        }
      }
      """
    Then the response status should be "403"
    And the account "test1" should not have an "ml-dsa-87" key pair

  Scenario: License generates a key pair for their account
    Given the current account is "test1"
    And the current account has 1 "license"
    And I am a license of account "test1"
    And I use an authentication token
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ml-dsa-87"
          }
        }
      }
      """
    Then the response status should be "403"
    And the account "test1" should not have an "ml-dsa-87" key pair

  Scenario: Anonymous generates a key pair for an account
    When I send a POST request to "/accounts/test1/public-keys" with the following:
      """
      {
        "data": {
          "type": "public-keys",
          "attributes": {
            "algorithm": "ml-dsa-87"
          }
        }
      }
      """
    Then the response status should be "401"
    And the account "test1" should not have an "ml-dsa-87" key pair
