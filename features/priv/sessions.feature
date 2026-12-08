@api/priv
Feature: Sessions
  Background:
    Given the following "accounts" exist:
      | Name    | Slug  |
      | Test 1  | test1 |
      | Test 2  | test2 |
    And I send the following headers:
      """
      { "Origin": "https://portal.keygen.sh" }
      """
    And I send and accept JSON

  Scenario: Endpoint should be accessible when account is disabled
    Given the account "test1" is canceled
    And I am an admin of account "test1"
    And the current account is "test1"
    And I authenticate with a session
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "200"

  # index
  Scenario: Admin lists their sessions with session authentication
    Given the current account is "test1"
    And the current account has 1 "user"
    And the current account has 2 "sessions" for the first "user" as "bearer"
    And the current account has 3 "sessions" for the last "user" as "bearer"
    And I am an admin of account "test1"
    And I authenticate with a session
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "200"
    And the response body should be an array of 3 "sessions"
    And the response body should be an array of 1 "session" with the following attributes:
      """
      { "current": true, "ip": "127.0.0.1" }
      """
    And the response body should be an array of 2 "sessions" with the following attributes:
      """
      { "current": false }
      """
    And the response body should be an array of 3 "sessions" with the following relationships:
      """
      {
        "bearer": {
          "links": { "related": "/v1/accounts/$account/users/$users[0]" },
          "data": { "type": "users", "id": "$users[0]" }
        }
      }
      """
    And sidekiq should have 0 "request-log" jobs

  Scenario: Admin lists their sessions with token authentication
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 2 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "200"
    And the response body should be an array of 2 "sessions"
    And the response body should be an array of 2 "sessions" with the following attributes:
      """
      { "current": false }
      """

  Scenario: Admin lists their sessions with a session without a token
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I authenticate with a session without a token
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "200"
    And the response body should be an array of 1 "session"
    And the response body should be an array of 1 "session" with the following attributes:
      """
      { "current": true }
      """

  Scenario: Admin lists their sessions with a limit
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 5 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions?limit=2"
    Then the response status should be "200"
    And the response body should be an array of 2 "sessions"

  Scenario: User lists their sessions
    Given the current account is "test1"
    And the current account has 2 "users"
    And the current account has 2 "sessions" for the first "user" as "bearer"
    And the current account has 1 "session" for the second "user" as "bearer"
    And the current account has 3 "sessions" for the last "user" as "bearer"
    And I am a user of account "test1"
    And I authenticate with a session
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "200"
    And the response body should be an array of 2 "sessions"

  Scenario: Admin lists sessions for another account
    Given the current account is "test1"
    And I am an admin of account "test2"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "401"

  Scenario: Anonymous lists sessions
    Given the current account is "test1"
    And the current account has 2 "sessions"
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "401"

  # show
  Scenario: Admin retrieves their session
    Given the current account is "test1"
    And the current account has 1 "session" for the first "user" as "bearer"
    And I am an admin of account "test1"
    And I authenticate with a session
    When I send a GET request to "/accounts/test1/sessions/$0"
    Then the response status should be "200"
    And the response body should be a "session" with the following attributes:
      """
      { "current": false }
      """

  Scenario: Admin retrieves their current session
    Given the current account is "test1"
    And the current account has 1 "session" for the first "user" as "bearer"
    And I am an admin of account "test1"
    And I authenticate with a session
    When I send a GET request to "/accounts/test1/sessions/current"
    Then the response status should be "200"
    And the response body should be a "session" with the following attributes:
      """
      { "current": true, "ip": "127.0.0.1" }
      """

  Scenario: Admin retrieves their current session with token authentication
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 1 "session" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions/current"
    Then the response status should be "404"

  Scenario: Admin retrieves a session for another user
    Given the current account is "test1"
    And the current account has 1 "user"
    And the current account has 1 "session" for the last "user" as "bearer"
    And I am an admin of account "test1"
    And I use an authentication token
    When I send a GET request to "/accounts/test1/sessions/$0"
    Then the response status should be "404"

  Scenario: User retrieves a session for another user
    Given the current account is "test1"
    And the current account has 1 "user"
    And the current account has 1 "session" for the first "user" as "bearer"
    And I am a user of account "test1"
    And I authenticate with a session
    When I send a GET request to "/accounts/test1/sessions/$0"
    Then the response status should be "404"

  # destroy
  Scenario: Admin revokes their current session
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I authenticate with a session
    When I send a DELETE request to "/accounts/test1/sessions/current"
    Then the response status should be "204"
    And the response headers should contain "Set-Cookie" with a cookie:
      """
      session_id=; domain=keygen.sh; expires=Thu, 01 Jan 1970 00:00:00 GMT; secure; samesite=None; partitioned;
      """
    And the current account should have 0 "sessions"
    And the current account should have 1 "token"

  Scenario: Admin revokes their current session by ID
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I authenticate with a session
    When I send a DELETE request to "/accounts/test1/sessions/$0"
    Then the response status should be "204"
    And the response headers should contain "Set-Cookie" with a cookie:
      """
      session_id=; domain=keygen.sh; expires=Thu, 01 Jan 1970 00:00:00 GMT; secure; samesite=None; partitioned;
      """
    And the current account should have 0 "sessions"

  Scenario: Admin revokes their current session without a token
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I authenticate with a session without a token
    When I send a DELETE request to "/accounts/test1/sessions/current"
    Then the response status should be "204"
    And the response headers should contain "Set-Cookie" with a cookie:
      """
      session_id=; domain=keygen.sh; expires=Thu, 01 Jan 1970 00:00:00 GMT; secure; samesite=None; partitioned;
      """
    And the current account should have 0 "sessions"

  Scenario: Admin revokes one of their other sessions
    Given the current account is "test1"
    And the current account has 2 "sessions" for the first "user" as "bearer"
    And I am an admin of account "test1"
    And I authenticate with a session
    When I send a DELETE request to "/accounts/test1/sessions/$0"
    Then the response status should be "204"
    And the response headers should not contain "Set-Cookie"
    And the current account should have 2 "sessions"

  Scenario: Admin revokes one of their sessions with token authentication
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 2 "sessions" for the first "user" as "bearer"
    When I send a DELETE request to "/accounts/test1/sessions/$0"
    Then the response status should be "204"
    And the response headers should not contain "Set-Cookie"
    And the current account should have 1 "session"

  Scenario: Admin revokes their current session with token authentication
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 1 "session" for the first "user" as "bearer"
    When I send a DELETE request to "/accounts/test1/sessions/current"
    Then the response status should be "404"
    And the current account should have 1 "session"

  Scenario: Admin revokes a session for another user
    Given the current account is "test1"
    And the current account has 1 "user"
    And the current account has 1 "session" for the last "user" as "bearer"
    And I am an admin of account "test1"
    And I authenticate with a session
    When I send a DELETE request to "/accounts/test1/sessions/$0"
    Then the response status should be "404"
    And the current account should have 2 "sessions"

  Scenario: User revokes a session for another user
    Given the current account is "test1"
    And the current account has 1 "user"
    And the current account has 1 "session" for the first "user" as "bearer"
    And I am a user of account "test1"
    And I authenticate with a session
    When I send a DELETE request to "/accounts/test1/sessions/$0"
    Then the response status should be "404"
    And the current account should have 2 "sessions"

  Scenario: Anonymous revokes a session
    Given the current account is "test1"
    And the current account has 1 "session"
    When I send a DELETE request to "/accounts/test1/sessions/$0"
    Then the response status should be "401"
    And the current account should have 1 "session"

  @ee
  Scenario: Admin revokes their current session and its child sessions
    Given the current account is "test1"
    And the current account has 1 isolated "environment"
    And I am an admin of account "test1"
    And I have a session with a child session for "isolated"
    And I authenticate with the first session
    When I send a DELETE request to "/accounts/test1/sessions/current"
    Then the response status should be "204"
    And the response headers should contain "Set-Cookie" with the cookie:
      """
      session_id=; domain=keygen.sh; expires=Thu, 01 Jan 1970 00:00:00 GMT; secure; samesite=None; partitioned;
      """
    And the response headers should contain "Set-Cookie" with the cookie:
      """
      session_id.$environments[0]=; domain=keygen.sh; expires=Thu, 01 Jan 1970 00:00:00 GMT; secure; samesite=None; partitioned;
      """
    And the current account should have 0 "sessions"

  @ee
  Scenario: Admin revokes their current child session without revoking its parent session
    Given the current account is "test1"
    And the current account has 1 isolated "environment"
    And I am an admin of account "test1"
    And I have a session with a child session for "isolated"
    And I authenticate with the first session for "isolated"
    And I send the following headers:
      """
      { "Keygen-Environment": "isolated" }
      """
    When I send a DELETE request to "/accounts/test1/sessions/current"
    Then the response status should be "204"
    And the response headers should not contain "Set-Cookie" with the cookie:
      """
      session_id=; domain=keygen.sh; expires=Thu, 01 Jan 1970 00:00:00 GMT; secure; samesite=None; partitioned;
      """
    And the response headers should contain "Set-Cookie" with the cookie:
      """
      session_id.$environments[0]=; domain=keygen.sh; expires=Thu, 01 Jan 1970 00:00:00 GMT; secure; samesite=None; partitioned;
      """
    And the current account should have 1 "session"

  @ee
  Scenario: Admin lists their sessions in an isolated environment
    Given the current account is "test1"
    And the current account has 1 isolated "environment"
    And I am an admin of account "test1"
    And I have a session with a child session for "isolated"
    And I authenticate with the first session for "isolated"
    And I send the following headers:
      """
      { "Keygen-Environment": "isolated" }
      """
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "200"
    And the response body should be an array of 1 "session"
    And the response body should be an array of 1 "session" with the following attributes:
      """
      { "current": true }
      """
