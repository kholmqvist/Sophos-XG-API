#!/bin/bash
#
# blackhole.sh - Add blackhole routes to all Sophos Firewalls (v23+) via REST API
# Usage: op run --env-file=.env -- ./blackhole.sh [--dry-run] [file ...]
#

set -euo pipefail

DRY_RUN=false
CLI_FILES=()

while [[ $# -gt 0 ]]; do
    case "$1" in
        -n|--dry-run)
            DRY_RUN=true
            shift
            ;;
        -h|--help)
            echo "Usage: op run --env-file=.env -- ./blackhole.sh [--dry-run] [file ...]"
            echo ""
            echo "Environment variables:"
            echo "  SOPHOS_<FW>_HOST       Firewall hostname or IP"
            echo "  SOPHOS_<FW>_API_TOKEN  Bearer API token (Administration > API access; also accepts SOPHOS_<FW>_API_KEY)"
            echo "  SOPHOS_<FW>_PORT       Optional per-firewall port (default: SOPHOS_API_PORT or 4444)"
            echo "  SOPHOS_API_PORT       Optional default API port (default: 4444)"
            echo "  SOPHOS_API_INSECURE   Set to 'false' to enforce TLS cert verification (default: true)"
            echo "  BLACKHOLE_FILE        Optional single input file override"
            exit 0
            ;;
        --)
            shift
            while [[ $# -gt 0 ]]; do
                CLI_FILES+=("$1")
                shift
            done
            ;;
        -*)
            echo "Unknown option: $1" >&2
            exit 1
            ;;
        *)
            CLI_FILES+=("$1")
            shift
            ;;
    esac
done

BLACKHOLE_FILES=("blackhole.txt" "blackhole_bruteforce.txt")
if [[ ${#CLI_FILES[@]} -gt 0 ]]; then
    BLACKHOLE_FILES=("${CLI_FILES[@]}")
elif [[ -n "${BLACKHOLE_FILE:-}" ]]; then
    BLACKHOLE_FILES=("${BLACKHOLE_FILE}")
fi

# Define firewall names (must match env var prefixes)
FIREWALLS=("FREJA" "ODENSE" "INDIA" "THAILAND" "ENGLAND" "USA")
DEFAULT_API_PORT="${SOPHOS_API_PORT:-4444}"
API_INSECURE="${SOPHOS_API_INSECURE:-true}"

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# Verify required tools
for cmd in curl jq; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
        echo -e "${RED}Error: ${cmd} is required but not installed${NC}" >&2
        exit 1
    fi
done

# Check if blackhole files exist
for bf in "${BLACKHOLE_FILES[@]}"; do
    if [[ ! -f "${bf}" ]]; then
        echo -e "${RED}Error: ${bf} not found${NC}" >&2
        exit 1
    fi
done

# Validate IPv4 address and CIDR prefix (0-32)
is_valid_ipv4_cidr() {
    local ip="$1"
    local cidr="$2"

    [[ "${cidr}" =~ ^[0-9]+$ ]] || return 1
    (( cidr >= 0 && cidr <= 32 )) || return 1

    local IFS='.'
    local -a octets
    read -r -a octets <<< "${ip}"
    [[ ${#octets[@]} -eq 4 ]] || return 1

    local o
    for o in "${octets[@]}"; do
        [[ "${o}" =~ ^[0-9]+$ ]] || return 1
        (( 10#${o} >= 0 && 10#${o} <= 255 )) || return 1
    done
    return 0
}

# Build JSON payload for POST /routing/static-unicast-routes/ipv4
build_payload() {
    local route_name="$1"
    local dest_ip="$2"
    local cidr="$3"
    local description="$4"

    jq -n \
        --arg name "${route_name}" \
        --arg dest "${dest_ip}" \
        --argjson cidr "${cidr}" \
        --arg desc "${description}" \
        '{
            name: $name,
            destinationAddressIpv4: $dest,
            cidr: $cidr,
            interface: { name: "Blackhole" },
            metric: 0,
            administrativeDistance: 1,
            description: $desc
        }'
}

# Format JSON error response from Sophos v23 API ({error, message, code})
format_api_error() {
    local body="$1"
    local parsed
    parsed=$(printf '%s' "${body}" | jq -r '
        [
            (.error // empty),
            (.code // empty),
            (.message // empty)
        ] | join(": ")
    ' 2>/dev/null || true)

    if [[ -n "${parsed}" ]]; then
        printf '%s' "${parsed}"
    elif [[ -n "${body}" ]]; then
        printf '%s' "${body}"
    else
        printf 'no details returned'
    fi
}

# Function to add a blackhole route on a single firewall
add_blackhole_route() {
    local fw_name="$1"
    local route_name="$2"
    local dest_ip="$3"
    local cidr="$4"
    local payload="$5"

    local host_var="SOPHOS_${fw_name}_HOST"
    local token_var="SOPHOS_${fw_name}_API_TOKEN"
    local key_var="SOPHOS_${fw_name}_API_KEY"
    local port_var="SOPHOS_${fw_name}_PORT"

    local host="${!host_var:-}"
    local api_key="${!token_var:-${!key_var:-}}"
    local port="${!port_var:-${DEFAULT_API_PORT}}"

    if [[ -z "${host}" || -z "${api_key}" ]]; then
        echo -e "  ${YELLOW}[SKIP]${NC} ${fw_name} - missing credentials"
        return 0
    fi

    local api_url="https://${host}:${port}/api/firewall-config/v1/routing/static-unicast-routes/ipv4"

    if [[ "${DRY_RUN}" == "true" ]]; then
        echo -e "  ${YELLOW}[DRY-RUN]${NC} ${fw_name} - POST ${api_url}"
        return 0
    fi

    local -a curl_opts=(
        -sS
        --connect-timeout 10
        --max-time 30
        -X POST
        -H "Authorization: Bearer ${api_key}"
        -H "Content-Type: application/json"
        -H "Accept: application/json"
        --data-raw "${payload}"
        -w "\n%{http_code}"
    )
    if [[ "${API_INSECURE}" == "true" ]]; then
        curl_opts+=(-k)
    fi

    local raw_response=""
    local curl_exit=0
    raw_response=$(curl "${curl_opts[@]}" "${api_url}" 2>&1) || curl_exit=$?

    if [[ ${curl_exit} -ne 0 ]]; then
        echo -e "  ${RED}[FAIL]${NC} ${fw_name} - ${dest_ip}/${cidr} (curl error ${curl_exit}: ${raw_response})"
        return 0
    fi

    local http_code="${raw_response##*$'\n'}"
    local body=""
    if [[ "${raw_response}" == *$'\n'* ]]; then
        body="${raw_response%$'\n'*}"
    fi

    case "${http_code}" in
        200|201)
            echo -e "  ${GREEN}[OK]${NC} ${fw_name} - ${dest_ip}/${cidr} (${route_name})"
            ;;
        409)
            local conflict_detail
            conflict_detail=$(format_api_error "${body}")
            echo -e "  ${YELLOW}[EXISTS]${NC} ${fw_name} - ${dest_ip}/${cidr} (${conflict_detail})"
            ;;
        401|403)
            local auth_detail
            auth_detail=$(format_api_error "${body}")
            echo -e "  ${RED}[AUTH]${NC} ${fw_name} - ${dest_ip}/${cidr} (HTTP ${http_code}: ${auth_detail})"
            ;;
        *)
            local err_detail
            err_detail=$(format_api_error "${body}")
            echo -e "  ${RED}[FAIL]${NC} ${fw_name} - ${dest_ip}/${cidr} (HTTP ${http_code}: ${err_detail})"
            ;;
    esac
}

# Main loop
if [[ "${DRY_RUN}" == "true" ]]; then
    echo "=== Adding Blackhole Routes (DRY RUN) ==="
else
    echo "=== Adding Blackhole Routes ==="
fi
echo ""

TODAY=$(date +%Y-%m-%d)

for BLACKHOLE_FILE in "${BLACKHOLE_FILES[@]}"; do
    echo "--- Processing ${BLACKHOLE_FILE} ---"
    echo ""

    while IFS= read -r line || [[ -n "${line}" ]]; do
        # Strip trailing CR for Windows line endings
        line="${line%$'\r'}"

        # Trim leading/trailing whitespace for comment/empty detection
        trimmed=$(printf '%s' "${line}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
        [[ -z "${trimmed}" || "${trimmed}" == \#* ]] && continue

        # Extract inline comment for description
        comment=""
        if [[ "${line}" == *"#"* ]]; then
            comment=$(printf '%s' "${line#*#}" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
        fi

        # Strip inline comments and whitespace from network
        network=$(printf '%s' "${line%%#*}" | tr -d '[:space:]')
        [[ -z "${network}" ]] && continue

        # Parse IP and CIDR
        if [[ "${network}" == *"/"* ]]; then
            dest_ip="${network%%/*}"
            cidr="${network#*/}"
        else
            dest_ip="${network}"
            cidr="32"
        fi

        if ! is_valid_ipv4_cidr "${dest_ip}" "${cidr}"; then
            echo -e "${RED}Skipping invalid IPv4/CIDR entry:${NC} ${network}" >&2
            continue
        fi

        # Normalize CIDR integer (strip any leading zeros)
        cidr=$((10#${cidr}))

        # Deterministic route name <= 20 chars using only [A-Za-z0-9_-]
        # (max: b-255_255_255_255-32 = 20 chars)
        route_name="b-${dest_ip//./_}-${cidr}"

        # Build description (maxLength 255 per OpenAPI spec)
        if [[ -n "${comment}" ]]; then
            description="Blackhole ${comment} ${TODAY}"
        else
            description="Blackhole ${TODAY}"
        fi
        description="${description:0:255}"

        payload=$(build_payload "${route_name}" "${dest_ip}" "${cidr}" "${description}")

        echo "Route: ${dest_ip}/${cidr} (name: ${route_name}) [${description}]"
        if [[ "${DRY_RUN}" == "true" ]]; then
            echo "  Payload: $(printf '%s' "${payload}" | jq -c .)"
        fi

        for fw in "${FIREWALLS[@]}"; do
            add_blackhole_route "${fw}" "${route_name}" "${dest_ip}" "${cidr}" "${payload}"
        done

        echo ""
    done < "${BLACKHOLE_FILE}"
done

echo "=== Done ==="
