#!/usr/bin/env bash

# Exit immediately if any command exits with a non-zero status.
set -e

# ------------------------------------------------------------------------------
# Configuration & defaults
# ------------------------------------------------------------------------------
# ENV_FILE: Optional mounted .env file used as a fallback for variables not
#           already provided via container environment (e.g. YAML environment:).
#           Defaults to DOTENV_CONFIG_PATH if non-empty, otherwise /app/.env.
ENV_FILE="${DOTENV_CONFIG_PATH:-/app/.env}"

# Environment variables required before database initialization and app startup.
MANDATORY_ENV_VARS=(
    NODE_ENV
    NT_DB_PATH
)

# ------------------------------------------------------------------------------
# String helpers
# ------------------------------------------------------------------------------
# Remove a matching pair of leading and trailing single- or double quotes.
strip_quotes () {
    local value="$1"

    if [[ "${value}" == \'*\' ]]; then
        value="${value#\'}"
        value="${value%\'}"
    elif [[ "${value}" == \"*\" ]]; then
        value="${value#\"}"
        value="${value%\"}"
    fi

    printf '%s' "${value}"
}

# ------------------------------------------------------------------------------
# Environment loading & validation
# ------------------------------------------------------------------------------
# Load KEY=VALUE pairs from ENV_FILE if it exists.
# Precedence: container environment: variables always win over ENV_FILE.
# Exporting here ensures initdb.sh, instrumentation.ts, dotenvx, and main.ts
# all observe the same merged environment (even with a custom DOTENV_CONFIG_PATH).
load_env_file () {
    if [ ! -f "${ENV_FILE}" ]; then
        return 0
    fi

    # Read line-by-line without stripping backslashes; handle final lines that
    # do not end with a newline.
    while IFS= read -r LINE || [ -n "${LINE}" ]; do
        # Strip trailing CR (for Windows CRLF files) and leading whitespace.
        LINE="${LINE%$'\r'}"
        LINE="${LINE#"${LINE%%[![:space:]]*}"}"

        # Skip blank lines and comment lines.
        if [ -z "${LINE}" ] || [[ "${LINE}" == \#* ]]; then
            continue
        fi

        # Support optional leading "export " syntax.
        LINE="${LINE#export }"

        # Ignore malformed lines that do not contain '='.
        if [[ "${LINE}" != *=* ]]; then
            continue
        fi

        # Split on the first '=' so values containing '=' (e.g. secrets/URLs)
        # remain intact, and trim any trailing whitespace from the key name.
        KEY="${LINE%%=*}"
        KEY="${KEY%"${KEY##*[![:space:]]}"}"
        VALUE="$(strip_quotes "${LINE#*=}")"

        # Prefer container environment: over ENV_FILE (even when explicitly set
        # to an empty string), except allow ENV_FILE to populate NT_DB_PATH if
        # the Dockerfile left it set to an empty string when built without
        # --build-arg NT_DB_PATH.
        if [[ ! -v "${KEY}" ]] || [[ "${KEY}" == "NT_DB_PATH" && -z "${!KEY}" ]]; then
            export "${KEY}=${VALUE}"
        fi
    done < "${ENV_FILE}"
}

# Verify that all mandatory variables have non-empty values after merging
# container environment: variables and ENV_FILE.
check_env () {
    for v in "${MANDATORY_ENV_VARS[@]}"; do
        if [ -z "${!v}" ]; then
            echo "Missing mandatory environment variable '${v}' in docker container environment or ${ENV_FILE}; aborting" >&2
            return 1
        fi
    done
}

# ------------------------------------------------------------------------------
# Startup sequence
# ------------------------------------------------------------------------------
load_env_file
check_env

# Initialize or migrate the SQLite database before starting the API server.
source /app/scripts/initdb.sh "${NT_DB_PATH}" /app/src/config/db.sql

# Hand off PID 1 to the backend application.
exec npm start