#!/usr/bin/env bats
#
# Which installation is looked up, and what the token is scoped to, for each
# combination of `owner` and `repositories`.

load 'test_helper'

setup_file() {
  load 'test_helper'
  generate_test_key
}

setup() {
  setup_test_env
}

teardown() {
  teardown_test_env
}

set_owner() {
  export BUILDKITE_PLUGIN_CREATE_GITHUB_APP_TOKEN_OWNER="$1"
}

set_repositories() {
  export BUILDKITE_PLUGIN_CREATE_GITHUB_APP_TOKEN_REPOSITORIES="$1"
}

assert_looked_up() {
  [ "$(calls_to /installation)" -eq 1 ]
  [ "$(calls_to "https://api.github.com/$1/installation")" -eq 1 ]
}

assert_no_requests() {
  [ -z "$(curl_calls)" ]
}

@test "neither input: looks up the current repository and scopes the token to it" {
  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "repos/test-owner/test-repo"
  [ "$(token_request_body)" = '{"repositories":["test-repo"]}' ]
}

@test "neither input: reads an https BUILDKITE_REPO" {
  export BUILDKITE_REPO="https://github.com/https-owner/https-repo.git"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "repos/https-owner/https-repo"
  [ "$(token_request_body)" = '{"repositories":["https-repo"]}' ]
}

@test "owner only: looks up the owner and leaves the token unscoped" {
  set_owner "other-owner"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "users/other-owner"
  [ "$(token_request_body)" = "{}" ]
}

@test "repositories only: looks up the first one under the current owner" {
  set_repositories "repo1,repo2"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "repos/test-owner/repo1"
  [ "$(token_request_body)" = '{"repositories":["repo1","repo2"]}' ]
}

@test "both inputs: looks up the first repository under the given owner" {
  set_owner "other-owner"
  set_repositories "repo1
repo2"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "repos/other-owner/repo1"
  [ "$(token_request_body)" = '{"repositories":["repo1","repo2"]}' ]
}

@test "mints a token for another repository when the app is not installed on the current one" {
  export BUILDKITE_REPO="git@github.com:test-owner/built-repo.git"
  export STUB_NOT_INSTALLED_ON="test-owner/built-repo"
  set_owner "test-owner"
  set_repositories "other-repo"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "repos/test-owner/other-repo"
  [ "$(token_request_body)" = '{"repositories":["other-repo"]}' ]
}

@test "blank repositories count as not set" {
  set_owner "other-owner"
  set_repositories " ,
 "

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "users/other-owner"
  [ "$(token_request_body)" = "{}" ]
}

@test "trims the owner" {
  set_owner " other-owner "

  run bash "$PRE_COMMAND"
  [ "$status" -eq 0 ]
  assert_looked_up "users/other-owner"

  : > "$CURL_LOG"
  set_repositories "other-owner/repo1"
  run bash "$PRE_COMMAND"
  [ "$status" -eq 0 ]
  assert_looked_up "repos/other-owner/repo1"
}

@test "blank inputs count as not set" {
  set_owner " "
  set_repositories " "

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "repos/test-owner/test-repo"
  [ "$(token_request_body)" = '{"repositories":["test-repo"]}' ]
}

@test "leaves none of its state variables to the job" {
  local name
  for name in _cgat_repository_names _cgat_target _cgat_target_owner _cgat_lookup_path; do
    export "$name=preset"
  done
  set_repositories "repo1"

  run bash -c 'source "$PRE_COMMAND" >/dev/null 2>&1; compgen -v'

  [ "$status" -eq 0 ]
  assert_output_contains "GITHUB_TOKEN"
  refute_output_contains "_cgat_"
}

@test "accepts owner/repo entries, matching the owner case-insensitively" {
  set_owner "other-owner"
  set_repositories "Other-Owner/repo1, repo2"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "repos/other-owner/repo1"
  [ "$(token_request_body)" = '{"repositories":["repo1","repo2"]}' ]
}

@test "keeps a repository name that looks like an echo option" {
  set_repositories "-n"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
  assert_looked_up "repos/test-owner/-n"
  [ "$(token_request_body)" = '{"repositories":["-n"]}' ]
}

@test "rejects an entry whose owner differs from the owner input" {
  set_owner "other-owner"
  set_repositories "repo1,third-owner/repo2"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 1 ]
  assert_output_contains "Repository 'third-owner/repo2' includes owner 'third-owner', which does not match the resolved owner 'other-owner'."
  assert_no_requests
}

@test "rejects an entry whose owner differs from the current owner" {
  set_repositories "other-owner/repo1"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 1 ]
  assert_output_contains "does not match the resolved owner 'test-owner'."
  assert_no_requests
}

@test "rejects malformed entries" {
  local entry
  for entry in "test-owner/repo/extra" "/repo" "test-owner/" "/"; do
    set_repositories "$entry"

    run bash "$PRE_COMMAND"

    [ "$status" -eq 1 ]
    assert_output_contains "Invalid repository '$entry'. Expected 'repository' or 'owner/repository'."
  done
  assert_no_requests
}

@test "does not need BUILDKITE_REPO when owner is set" {
  unset BUILDKITE_REPO
  set_owner "other-owner"

  run bash "$PRE_COMMAND"
  [ "$status" -eq 0 ]

  set_repositories "repo1"
  run bash "$PRE_COMMAND"
  [ "$status" -eq 0 ]
}

@test "ignores an unparseable BUILDKITE_REPO when owner is set" {
  export BUILDKITE_REPO="git@gitlab.com:group/project.git"
  set_owner "other-owner"
  set_repositories "repo1"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 0 ]
}

@test "fails without BUILDKITE_REPO when the owner is defaulted from it" {
  unset BUILDKITE_REPO
  set_repositories "test-owner/repo1"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 1 ]
  assert_output_contains "BUILDKITE_REPO environment variable not set"
  assert_no_requests
}

@test "fails on an unparseable BUILDKITE_REPO when it is needed" {
  export BUILDKITE_REPO="git@gitlab.com:group/project.git"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 1 ]
  assert_output_contains "Unable to parse repository from BUILDKITE_REPO: git@gitlab.com:group/project.git"
  assert_no_requests
}

@test "the not-installed error names the repository that was looked up" {
  export STUB_INSTALLATION_HTTP_CODE="404"
  set_owner "other-owner"
  set_repositories "repo1,repo2"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 1 ]
  assert_output_contains "GitHub App is not installed on other-owner/repo1"
  assert_output_contains "Select the organization/account: other-owner"
}

@test "the not-installed error names the owner that was looked up" {
  export STUB_INSTALLATION_HTTP_CODE="404"
  set_owner "other-owner"

  run bash "$PRE_COMMAND"

  [ "$status" -eq 1 ]
  grep -qx "❌ Error: GitHub App is not installed on other-owner" <<< "$output"
}
