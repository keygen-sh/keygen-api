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
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should not be "403"

  Scenario: Admin lists their account's public keys
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "200"
    And the response should contain a valid signature header for "test1"
    And the response body should be an array of 5 "public-keys"
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "ed25519", "signatureAlgorithms": ["ed25519"], "key": "$~accounts[0].ed25519_public_key" }
      """
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "rsa-2048", "signatureAlgorithms": ["rsa-pss-sha256", "rsa-sha256"], "key": "$~accounts[0].public_key" }
      """
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "ecdsa-p256", "signatureAlgorithms": ["ecdsa-p256"], "key": "$~accounts[0].ecdsa_public_key" }
      """
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "ecdsa-p384", "signatureAlgorithms": ["ecdsa-p384"], "key": "$~accounts[0].ecdsa_p384_public_key" }
      """
    And the response body should be an array of 1 "public-key" with the following attributes:
      """
      { "algorithm": "ml-dsa-87", "signatureAlgorithms": ["ml-dsa-87"], "key": "$~accounts[0].ml_dsa_public_key" }
      """
    And sidekiq should have 0 "request-log" jobs

  Scenario: Admin retrieves their account's ed25519 public key
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys/ed25519"
    Then the response status should be "200"
    And the response should contain a valid signature header for "test1"
    And the response body should be a "public-key" with the following attributes:
      """
      { "algorithm": "ed25519", "signatureAlgorithms": ["ed25519"], "key": "$~accounts[0].ed25519_public_key" }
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
    Given I am an admin of account "test1"
    And the current account is "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys/ml-dsa-87"
    Then the response status should be "200"
    And the response body should be a "public-key" with the following attributes:
      """
      { "algorithm": "ml-dsa-87", "signatureAlgorithms": ["ml-dsa-87"], "key": "$~accounts[0].ml_dsa_public_key" }
      """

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
    And the response body should be an array of 5 "public-keys"

  Scenario: Read-only lists their account's public keys
    Given the current account is "test1"
    And the current account has 1 "read-only"
    And I am a read only of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "200"
    And the response body should be an array of 5 "public-keys"

  Scenario: Product lists their account's public keys
    Given the current account is "test1"
    And the current account has 1 "product"
    And I am a product of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "200"
    And the response body should be an array of 5 "public-keys"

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
    Then the response status should be "200"
    And the response body should be an array of 5 "public-keys"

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
    Then the response status should be "200"
    And the response body should be an array of 5 "public-keys"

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
    Then the response status should be "200"

  Scenario: Anonymous lists an account's public keys
    When I send a GET request to "/accounts/test1/public-keys"
    Then the response status should be "401"
