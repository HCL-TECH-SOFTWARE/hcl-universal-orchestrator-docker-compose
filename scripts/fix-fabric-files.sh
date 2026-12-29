#!/bin/sh
# Prepares the Agentic Fabric file prerequisites. Runs on every `up` and is idempotent.
#   (a) fails fast (exit 1) when a required secret is empty or malformed, printing NAMES only
#   (b) builds the combined CA bundle (public roots + UnO CA)
#   (c) fixes key permissions so non-root containers can read them
# Mounts: /fabric = ./security/fabric
set -eu

# Secrets embedded in URLs/DSNs must be URL-safe because compose cannot URL-encode. Hex values
# (`openssl rand -hex 32`) always satisfy this.
URL_SAFE_RE='^[A-Za-z0-9._~-]+$'

# Checked for non-empty AND the URL-safe charset.
STRICT_VARS="VALKEY_PASSWORD \
FABRIC_POLICY_MANAGER_PGPASSWORD FABRIC_MEMORY_PGPASSWORD FABRIC_GUARDRAILS_PGPASSWORD \
FABRIC_EVAL_PGPASSWORD FABRIC_AUDIT_PGPASSWORD FABRIC_LANGFUSE_PGPASSWORD \
FABRIC_LITELLM_PGPASSWORD FABRIC_AGNTCY_PGPASSWORD \
FABRIC_LITELLM_MASTER_KEY FABRIC_LITELLM_SALT_KEY FABRIC_LITELLM_UI_PASSWORD \
FABRIC_LANGFUSE_ENCRYPTION_KEY FABRIC_LANGFUSE_PUBLIC_KEY FABRIC_LANGFUSE_SECRET_KEY \
FABRIC_LANGFUSE_INIT_USER_PASSWORD FABRIC_CLICKHOUSE_PASSWORD FABRIC_MINIO_ROOT_PASSWORD"

# Non-empty only: base64 values (contain + / =) and the provider key (not placed in a URL;
# provider keys may legitimately contain underscores).
LOOSE_VARS="FABRIC_LANGFUSE_NEXTAUTH_SECRET FABRIC_LANGFUSE_SALT OPENAI_API_KEY"

get_var() {
    eval "printf '%s' \"\${$1:-}\""
}

BAD=""
for name in $STRICT_VARS; do
    val=$(get_var "$name")
    if [ -z "$val" ] || ! printf '%s' "$val" | grep -Eq "$URL_SAFE_RE"; then
        BAD="$BAD $name"
    fi
done
for name in $LOOSE_VARS; do
    val=$(get_var "$name")
    if [ -z "$val" ]; then
        BAD="$BAD $name"
    fi
done
if [ -n "$BAD" ]; then
    echo "ERROR: these secrets are empty or contain characters outside [A-Za-z0-9._~-]:" >&2
    for name in $BAD; do echo "  - $name" >&2; done
    echo "Generate values with: openssl rand -hex 32 (see README)." >&2
    exit 1
fi

# (b) Atomic build: write a temp file then rename, so a reader never sees a half-written bundle.
# Combined bundle (not the bare UnO CA): SSL_CERT_FILE replaces the default roots, and fabric
# services also call public endpoints.
mkdir -p /fabric/ca-bundle
cat /etc/ssl/certs/ca-certificates.crt /fabric/ca/ca.crt > /fabric/ca-bundle/ca-bundle.crt.tmp
mv /fabric/ca-bundle/ca-bundle.crt.tmp /fabric/ca-bundle/ca-bundle.crt
chmod 0644 /fabric/ca-bundle/ca-bundle.crt

# (c) Non-root containers must read the keys (the Helm chart uses 0444).
for d in /fabric /fabric/https /fabric/jwt /fabric/ca /fabric/ca-bundle; do
    if [ -d "$d" ]; then chmod 0755 "$d"; fi
done
chmod 0644 /fabric/https/tls.key /fabric/jwt/tls.key

echo "fix-fabric-files: OK"
