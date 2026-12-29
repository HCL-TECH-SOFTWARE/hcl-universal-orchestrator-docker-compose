#!/bin/sh
# Generates (or upgrades) the UnO all-in-one TLS material under /security_data.
#
# Design (plan D5): ONE shared leaf (tls.crt/tls.key) signed by ONE UnO CA, whose SAN list covers
# every container hostname.
#   - The CA is never regenerated.
#   - tls.key is REUSED on re-issue, so the UnO WAJWT public key (jwt/tls.crt) stays stable and
#     already-issued tokens keep verifying.
#   - agenticbuilder/jwt, kafka_ssl/{pass.txt,jaas.config} and fabric/jwt are never deleted.
# Running containers keep the old leaf until restarted (bind-mount content changes do not
# trigger a recreate): run `up -d --force-recreate` after a re-issue.
cd /security_data

UNO_TRUSTSTORE_PASSWORD="${UNO_TRUSTSTORE_PASSWORD:-changeit}"
UNO_TRUSTSTORE_ALIAS="${UNO_TRUSTSTORE_ALIAS:-uno-custom-ca}"
UNO_TRUSTSTORE_FILE="uno-truststore.p12"
UNO_CERT_VERSION="${UNO_CERT_VERSION:-}"
VERSION_MARKER=".uno-cert-version"
KEYSTORE_PASSWORD="changeit"
TRUSTSTORE_PASSWORD="changeit"

VERSION_CHANGED=false
if [ -n "$UNO_CERT_VERSION" ]; then
    if [ ! -f "$VERSION_MARKER" ] || [ "$(cat "$VERSION_MARKER")" != "$UNO_CERT_VERSION" ]; then
        VERSION_CHANGED=true
    fi
fi

# Optional operator-supplied SANs, e.g. "DNS:myhost.example.com,IP:10.0.0.5". Kept out of the
# SHARED_SANS line on purpose: that line must stay a single, greppable definition.
EXTRA_SANS=""
if [ -n "${UNO_CERT_EXTRA_SANS:-}" ]; then
    EXTRA_SANS=",${UNO_CERT_EXTRA_SANS}"
fi

# Single source of truth for the leaf SAN list (keep in sync with every long-running service).
SHARED_SANS="DNS:127.0.0.1,IP:127.0.0.1,DNS:localhost,DNS:host.docker.internal,DNS:hcl-uno-console-aio,DNS:hcl-uno-externalpod,DNS:hcl-uno-plugins,DNS:hcl-uno-keycloak-ssl,DNS:hcl-uno-mongodb-server,DNS:hcl-uno-kafka-0,DNS:hcl-uno-agentic-runner-prod,DNS:hcl-uno-agentic-runner-test,DNS:hcl-uno-agentic-cm,DNS:hcl-uno-agentic-ams,DNS:hcl-uno-valkey,DNS:hcl-uno-pgvector,DNS:hcl-uno-fabric-frontend-bff,DNS:hcl-uno-fabric-policy-manager,DNS:hcl-uno-fabric-guardrails,DNS:hcl-uno-fabric-memory,DNS:hcl-uno-fabric-eval-service,DNS:hcl-uno-fabric-eval-worker,DNS:hcl-uno-fabric-ai-gateway,DNS:hcl-uno-fabric-opa,DNS:hcl-uno-fabric-oci-registry,DNS:hcl-uno-fabric-audit-consumer,DNS:hcl-uno-agntcy-apiserver,DNS:hcl-uno-agntcy-reconciler,DNS:hcl-uno-langfuse-web,DNS:hcl-uno-langfuse-worker,DNS:hcl-uno-langfuse-clickhouse,DNS:hcl-uno-langfuse-minio${EXTRA_SANS}"

create_uno_truststore() {
    if [ ! -f "ca.crt" ]; then
        echo "CA certificate not found. Cannot create ${UNO_TRUSTSTORE_FILE}."
        return 1
    fi

    if [ -f "${UNO_TRUSTSTORE_FILE}" ] && keytool -list -keystore "${UNO_TRUSTSTORE_FILE}" -storetype PKCS12 -storepass "$UNO_TRUSTSTORE_PASSWORD" -alias "$UNO_TRUSTSTORE_ALIAS" >/dev/null 2>&1; then
        echo "UnO truststore already exists. Skipping generation."
        return 0
    fi

    echo "Generating UnO truststore..."
    rm -f "${UNO_TRUSTSTORE_FILE}"
    keytool -importcert -noprompt -alias "$UNO_TRUSTSTORE_ALIAS" -file ca.crt -keystore "${UNO_TRUSTSTORE_FILE}" -storetype PKCS12 -storepass "$UNO_TRUSTSTORE_PASSWORD"
}

# Prints every required SAN that is absent from tls.crt (one per line); prints nothing if all
# are present. Requires OpenSSL >= 1.1.1 for `x509 -ext`.
missing_sans() {
    # `IP Address:` is how OpenSSL prints IP SANs; normalise to the `IP:` input syntax.
    present=$(openssl x509 -in tls.crt -noout -ext subjectAltName 2>/dev/null \
        | tail -n +2 | tr ',' '\n' | sed 's/^ *//; s/ *$//; s/^IP Address:/IP:/')
    echo "$SHARED_SANS" | tr ',' '\n' | while IFS= read -r san; do
        [ -n "$san" ] || continue
        if ! printf '%s\n' "$present" | grep -Fqx "$san"; then
            echo "$san"
        fi
    done
}

# (Re)issues tls.crt for SHARED_SANS, signed by the existing CA.
issue_shared_leaf() {
    # Reuse the key when present: keeps the WAJWT public key stable across re-issues.
    if [ ! -f tls.key ]; then
        echo "Generating server private key..."
        openssl genrsa -out tls.key 4096
    fi

    echo "Generating server certificate signing request (CSR)..."
    openssl req -new -key tls.key -out server.csr -subj "/CN=UNO CUSTOM Server" \
    -addext "subjectAltName = ${SHARED_SANS}"

    echo "Generating server certificate signed by CA..."
    openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
    -out tls.crt -days 36500 -sha256 -copy_extensions copy \
    -extensions san
    rm -f server.csr
}

# Overwrites every per-component copy of the shared leaf. Only `rm -f` of individual files is
# used: never delete directories holding keys that must survive (agenticbuilder/jwt, fabric/jwt,
# kafka_ssl/{pass.txt,jaas.config}).
distribute_shared_leaf() {
    mkdir -p certs jwt ext_agt_depot mongo_ssl kafka_ssl keycloak_ssl agenticbuilder pgvector_ssl valkey_ssl fabric/https fabric/ca

    for d in certs ext_agt_depot kafka_ssl agenticbuilder pgvector_ssl valkey_ssl; do
        cp -f ca.crt "$d/ca.crt"
        cp -f tls.crt "$d/tls.crt"
        cp -f tls.key "$d/tls.key"
    done
    cp -f tls.key jwt/tls.key
    cp -f tls.crt jwt/tls.crt

    cp -f ca.crt mongo_ssl/ca.crt
    # MongoDB wants key + cert merged into one PEM file.
    cat tls.key tls.crt > mongo_ssl/tls.pem

    cp -f tls.crt fabric/https/tls.crt
    cp -f tls.key fabric/https/tls.key
    cp -f ca.crt fabric/ca/ca.crt

    echo "Generating Kafka keystore..."
    # The keystore embeds the leaf, so it must be rebuilt (delete first: keytool refuses to
    # overwrite an existing alias).
    rm -f kafka_ssl/kafka.keystore.jks kafka_ssl/kafka_keystore.p12
    ( cd kafka_ssl || exit 1
      openssl pkcs12 -export -in tls.crt -inkey tls.key -out kafka_keystore.p12 -name kafka -password pass:$KEYSTORE_PASSWORD
      keytool -importkeystore -deststorepass $KEYSTORE_PASSWORD -destkeypass $KEYSTORE_PASSWORD -destkeystore kafka.keystore.jks -srckeystore kafka_keystore.p12 -srcstoretype PKCS12 -srcstorepass $KEYSTORE_PASSWORD  -destalias localhost -srcalias kafka
      keytool -import -file ca.crt -alias caroot -keystore kafka.keystore.jks -storepass $TRUSTSTORE_PASSWORD -noprompt
      # The CA is unchanged on re-issue, so the truststore is only built when missing.
      if [ ! -f kafka.truststore.jks ]; then
          keytool -import -file ca.crt -alias caroot -keystore kafka.truststore.jks -storepass $TRUSTSTORE_PASSWORD -noprompt
      fi
      # Apache Kafka image reads keystore/truststore passwords from credentials files.
      if [ ! -f pass.txt ]; then
          printf "%s\n" "$KEYSTORE_PASSWORD" > pass.txt
      fi
      # Broker-side JAAS for SASL/PLAIN clients (wauser/wauser) on SASL_SSL listener.
      if [ ! -f jaas.config ]; then
          cat > jaas.config << 'JAAS'
KafkaServer {
  org.apache.kafka.common.security.plain.PlainLoginModule required
  username="wauser"
  password="wauser"
  user_wauser="wauser";
};
JAAS
      fi
    ) || return 1

    cp -f kafka_ssl/kafka.keystore.jks keycloak_ssl/keycloakserver.keystore
    cp -f kafka_ssl/kafka.truststore.jks keycloak_ssl/keycloakserver.truststore
}

# Agentic Builder system-JWT keypair; created once, never rotated here.
ensure_ab_jwt() {
    if [ -f agenticbuilder/jwt/jwt.crt ]; then
        return 0
    fi
    echo "Creating JWT directory for Agentic Builder"
    mkdir -p agenticbuilder/jwt
    openssl genrsa -out agenticbuilder/jwt/jwt.key 4096
    openssl req -new -key agenticbuilder/jwt/jwt.key -out agenticbuilder/jwt/jwt.csr -subj "/CN=agenticbuilder_jwt"
    openssl x509 -req -in agenticbuilder/jwt/jwt.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
    -out agenticbuilder/jwt/jwt.crt -days 36500 -sha256
    rm -f agenticbuilder/jwt/jwt.csr
}

# Fabric system-JWT keypair (iss=asap-system, RS256 => RSA 2048). Not a TLS key; created once.
ensure_fabric_jwt() {
    if [ -f fabric/jwt/tls.crt ]; then
        return 0
    fi
    echo "Creating fabric system JWT keypair"
    mkdir -p fabric/jwt
    openssl genrsa -out fabric/jwt/tls.key 2048
    openssl req -new -key fabric/jwt/tls.key -out fabric/jwt/tls.csr -subj "/CN=fabric-system"
    openssl x509 -req -in fabric/jwt/tls.csr -CA ca.crt -CAkey ca.key -CAcreateserial \
    -out fabric/jwt/tls.crt -days 36500 -sha256
    rm -f fabric/jwt/tls.csr
}

# Copies the current leaf into fabric/ when those dirs are missing (installs that skipped re-issue).
ensure_fabric_https_copies() {
    mkdir -p fabric/https fabric/ca
    [ -f fabric/https/tls.crt ] || cp -f tls.crt fabric/https/tls.crt
    [ -f fabric/https/tls.key ] || cp -f tls.key fabric/https/tls.key
    [ -f fabric/ca/ca.crt ] || cp -f ca.crt fabric/ca/ca.crt
}

# True when ca.crt carries keyUsage with keyCertSign. Python >= 3.13 enables
# VERIFY_X509_STRICT in ssl.create_default_context() (used by httpx), which rejects a CA without
# it: "CA cert does not include key usage extension".
ca_has_key_usage() {
    openssl x509 -in ca.crt -noout -ext keyUsage 2>/dev/null | grep -q "Certificate Sign"
}

# Re-signs ca.crt with the SAME key and subject and explicit CA extensions (basicConstraints,
# keyUsage, key identifiers). Certificates already issued by this CA stay valid: same issuer
# name and same key, hence the same key identifier. Requires ca.key.
resign_ca() {
    if [ "$(openssl x509 -in ca.crt -noout -pubkey)" != "$(openssl pkey -in ca.key -pubout)" ]; then
        echo "ERROR: ca.key does not match ca.crt; not re-signing the CA"
        return 1
    fi
    cat > ca-ext.cnf << 'EXT'
[v3_uno_ca]
basicConstraints = critical, CA:TRUE
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always
EXT
    openssl x509 -in ca.crt -signkey ca.key -sha256 -days 36500 -clrext \
        -extfile ca-ext.cnf -extensions v3_uno_ca -out ca.crt.new || { rm -f ca-ext.cnf ca.crt.new; return 1; }
    rm -f ca-ext.cnf
    mv -f ca.crt.new ca.crt
}

# Existing installs: add keyUsage to the CA in place, then refresh every copy of ca.crt and the
# truststores that embed it (the leaf itself is unchanged).
upgrade_ca_key_usage() {
    ca_has_key_usage && return 0
    if [ ! -f ca.key ]; then
        echo "WARNING: ca.crt has no keyUsage extension and ca.key is not available (customer CA):"
        echo "WARNING: Python >= 3.13 clients (httpx) will reject it; issue a CA with keyUsage=keyCertSign."
        return 0
    fi
    echo "Upgrading CA certificate: adding keyUsage (same key and subject)"
    resign_ca || return 1
    rm -f "${UNO_TRUSTSTORE_FILE}" kafka_ssl/kafka.truststore.jks
    create_uno_truststore
    distribute_shared_leaf
    date -u +"%Y-%m-%dT%H:%M:%SZ" > .ca-upgraded
}

finish() {
    cd /
    chown default:root -R security_data
    chmod 775 -R security_data
    echo "Certificates generated in /security_data:"
    ls -l /security_data
}

if [ -f "ca.crt" ]; then
    echo "CA certificate already exists. Skipping CA generation."
    upgrade_ca_key_usage || exit 1
    create_uno_truststore

    MISSING=$(missing_sans)
    if [ -n "$MISSING" ] || [ "$VERSION_CHANGED" = true ]; then
        if [ -f ca.key ]; then
            echo "Re-issuing shared leaf (version: ${UNO_CERT_VERSION:-unchanged}; missing SANs: $(echo "$MISSING" | tr '\n' ' '))"
            issue_shared_leaf
            distribute_shared_leaf
            date -u +"%Y-%m-%dT%H:%M:%SZ" > .leaf-reissued
        else
            echo "WARNING: shared leaf needs re-issuance and ca.key is not available (customer CA); missing SANs: $(echo "$MISSING" | tr '\n' ' ')"
            echo "WARNING: issue a leaf with the current SHARED_SANS list; continuing without re-issuing."
        fi
    fi

    if [ -n "$UNO_CERT_VERSION" ]; then
        printf '%s\n' "$UNO_CERT_VERSION" > "$VERSION_MARKER"
    fi

    if [ -f ca.key ]; then
        ensure_fabric_jwt
    fi
    ensure_fabric_https_copies
    finish
    exit 0
fi

echo "Generating CA private key..."
openssl genrsa -out ca.key 4096

echo "Generating CA certificate..."
openssl req -x509 -new -nodes -key ca.key -sha256 \
-days 36500 -out ca.crt -subj "/CN=UNO CUSTOM CA"
# Explicit CA extensions incl. keyUsage (the req defaults depend on the image's openssl.cnf).
resign_ca || exit 1

issue_shared_leaf
create_uno_truststore

# Fresh-CA branch only: start from clean component directories.
rm -rf certs jwt ext_agt_depot mongo_ssl kafka_ssl keycloak_ssl agenticbuilder pgvector_ssl valkey_ssl fabric

distribute_shared_leaf
echo "Copying Agentic Builder security files"
ensure_ab_jwt
ensure_fabric_jwt
if [ -n "$UNO_CERT_VERSION" ]; then
    printf '%s\n' "$UNO_CERT_VERSION" > "$VERSION_MARKER"
fi
finish
