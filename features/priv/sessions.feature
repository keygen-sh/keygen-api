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
      { "ip": "127.0.0.1" }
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
    And the response headers should contain the following:
      """
      { "Keygen-Session": null }
      """
    And the response body should be an array of 2 "sessions"

  Scenario: Admin lists their sessions with a session without a token
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I authenticate with a session without a token
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "200"
    And the response headers should contain the following:
      """
      { "Keygen-Session": "$sessions[0]" }
      """
    And the response body should be an array of 1 "session"

  Scenario: Admin lists their sessions with a limit
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 5 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions?limit=2"
    Then the response status should be "200"
    And the response body should be an array of 2 "sessions"

  Scenario: Admin lists their sessions with the default limit
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 19 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions"
    Then the response status should be "200"
    And the response body should be an array of 10 "sessions"

  Scenario: Admin lists their sessions with a limit that is too high
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 19 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions?limit=250"
    Then the response status should be "400"

  Scenario: Admin lists their sessions with offset pagination
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 19 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions?page[number]=4&page[size]=5"
    Then the response status should be "200"
    And the response body should be an array of 4 "sessions"
    And the response body should contain the following links:
      """
      {
        "self": "/-/accounts/test1/sessions?page[number]=4&page[size]=5",
        "prev": "/-/accounts/test1/sessions?page[number]=3&page[size]=5",
        "first": "/-/accounts/test1/sessions?page[number]=1&page[size]=5",
        "meta": {
          "pages": 4,
          "count": 19
        }
      }
      """

  Scenario: Admin lists their sessions with offset pagination and a page size that is too high
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 19 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions?page[number]=1&page[size]=250"
    Then the response status should be "400"

  Scenario: Admin lists their sessions with keyset pagination (first page)
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 19 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions?page[size]=5&page[cursor]="
    Then the response status should be "200"
    And the response body should be an array of 5 "sessions"
    And the response body should contain the following links:
      """
      {
        "self": "/-/accounts/test1/sessions?page[cursor]=&page[size]=5",
        "next": "/-/accounts/test1/sessions?page[cursor]=$sessions[-5]&page[size]=5"
      }
      """

  Scenario: Admin lists their sessions with keyset pagination (next page)
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 19 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions?page[size]=5&page[cursor]=$sessions[-5]"
    Then the response status should be "200"
    And the response body should be an array of 5 "sessions"
    And the response body should contain the following links:
      """
      {
        "self": "/-/accounts/test1/sessions?page[cursor]=$sessions[-5]&page[size]=5",
        "next": "/-/accounts/test1/sessions?page[cursor]=$sessions[-10]&page[size]=5"
      }
      """

  Scenario: Admin lists their sessions with keyset pagination (last page)
    Given the current account is "test1"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 19 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions?page[size]=5&page[cursor]=$sessions[-15]"
    Then the response status should be "200"
    And the response body should be an array of 4 "sessions"
    And the response body should contain the following links:
      """
      {
        "self": "/-/accounts/test1/sessions?page[cursor]=$sessions[-15]&page[size]=5",
        "next": null
      }
      """

  Scenario: Admin lists their sessions with keyset pagination scoped to their own sessions
    Given the current account is "test1"
    And the current account has 1 "user"
    And I am an admin of account "test1"
    And I use an authentication token
    And the current account has 3 "sessions" for the last "user" as "bearer"
    And the current account has 2 "sessions" for the first "user" as "bearer"
    When I send a GET request to "/accounts/test1/sessions?page[size]=5&page[cursor]="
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

  Scenario: Admin retrieves their current session
    Given the current account is "test1"
    And the current account has 1 "session" for the first "user" as "bearer"
    And I am an admin of account "test1"
    And I authenticate with a session
    When I send a GET request to "/accounts/test1/sessions/$1"
    Then the response status should be "200"
    And the response headers should contain the following:
      """
      { "Keygen-Session": "$sessions[1]" }
      """
    And the response body should be a "session" with the following attributes:
      """
      { "ip": "127.0.0.1" }
      """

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
    When I send a DELETE request to "/accounts/test1/sessions/$0"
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
    When I send a DELETE request to "/accounts/test1/sessions/$0"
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
    When I send a DELETE request to "/accounts/test1/sessions/$1"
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
    And the response headers should contain the following:
      """
      { "Keygen-Session": "$sessions[1]" }
      """
    And the response body should be an array of 1 "session"
