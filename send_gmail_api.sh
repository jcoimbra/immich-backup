#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  send_gmail_api.sh --subject "Subject" --body "Message body" [options]

Options:
  --subject TEXT     Email subject (required)
  --body TEXT        Email body (required)
  --to EMAIL         Override recipient (optional)
  --from EMAIL       Override sender (optional)
  --env FILE         Env file path (default: ~/.config/immich_notify/gmail.env)
  -h, --help         Show help

Env file variables:
  GMAIL_CLIENT_ID
  GMAIL_CLIENT_SECRET
  GMAIL_REFRESH_TOKEN
  GMAIL_FROM
  GMAIL_TO

OAuth scope expected for the refresh token:
  https://www.googleapis.com/auth/gmail.send
EOF
}

log() {
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"
}

fail() {
  log "ERROR: $*" >&2
  exit 1
}

ENV_FILE="${HOME}/.config/immich_notify/gmail.env"
SUBJECT=""
BODY=""
TO_OVERRIDE=""
FROM_OVERRIDE=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --subject) SUBJECT="${2:-}"; shift 2 ;;
    --body) BODY="${2:-}"; shift 2 ;;
    --to) TO_OVERRIDE="${2:-}"; shift 2 ;;
    --from) FROM_OVERRIDE="${2:-}"; shift 2 ;;
    --env) ENV_FILE="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown argument: $1" ;;
  esac
done

[[ -n "$SUBJECT" ]] || fail "--subject is required"
[[ -n "$BODY" ]] || fail "--body is required"
[[ -f "$ENV_FILE" ]] || fail "env file not found: $ENV_FILE"

# shellcheck disable=SC1090
source "$ENV_FILE"

[[ -n "${GMAIL_CLIENT_ID:-}" ]] || fail "GMAIL_CLIENT_ID is missing in $ENV_FILE"
[[ -n "${GMAIL_CLIENT_SECRET:-}" ]] || fail "GMAIL_CLIENT_SECRET is missing in $ENV_FILE"
[[ -n "${GMAIL_REFRESH_TOKEN:-}" ]] || fail "GMAIL_REFRESH_TOKEN is missing in $ENV_FILE"
[[ -n "${GMAIL_FROM:-}" ]] || fail "GMAIL_FROM is missing in $ENV_FILE"
[[ -n "${GMAIL_TO:-}" ]] || fail "GMAIL_TO is missing in $ENV_FILE"

FROM="${FROM_OVERRIDE:-$GMAIL_FROM}"
TO="${TO_OVERRIDE:-$GMAIL_TO}"

TOKEN_RESPONSE="$(
  curl -sS https://oauth2.googleapis.com/token \
    -d client_id="$GMAIL_CLIENT_ID" \
    -d client_secret="$GMAIL_CLIENT_SECRET" \
    -d refresh_token="$GMAIL_REFRESH_TOKEN" \
    -d grant_type=refresh_token
)"

ACCESS_TOKEN="$(printf '%s' "$TOKEN_RESPONSE" | sed -n 's/.*"access_token"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')"
[[ -n "$ACCESS_TOKEN" ]] || fail "could not obtain access token. Response: $TOKEN_RESPONSE"

RAW_EMAIL="$(
  printf "From: %s\nTo: %s\nSubject: %s\nContent-Type: text/plain; charset=UTF-8\n\n%s\n" \
    "$FROM" "$TO" "$SUBJECT" "$BODY" \
  | base64 \
  | tr -d '\n' \
  | tr '+/' '-_' \
  | tr -d '='
)"

TMP_RESPONSE="$(mktemp /tmp/opencode/send_gmail_api.XXXXXX)"
HTTP_CODE="$(
  curl -sS -o "$TMP_RESPONSE" -w "%{http_code}" \
    -X POST "https://gmail.googleapis.com/gmail/v1/users/me/messages/send" \
    -H "Authorization: Bearer $ACCESS_TOKEN" \
    -H "Content-Type: application/json" \
    -d "{\"raw\":\"$RAW_EMAIL\"}"
)"

if [[ "$HTTP_CODE" != "200" ]]; then
  RESPONSE_BODY="$(cat "$TMP_RESPONSE")"
  rm -f "$TMP_RESPONSE"
  fail "gmail send failed (HTTP $HTTP_CODE): $RESPONSE_BODY"
fi

rm -f "$TMP_RESPONSE"
log "Email sent successfully to $TO"
