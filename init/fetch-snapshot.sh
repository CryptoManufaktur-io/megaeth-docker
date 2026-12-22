#!/usr/bin/env bash
set -euo pipefail

# Only log in to gcloud when something has to be downloaded, so that a restart of an
# already initialized node does not depend on the bucket credentials still being valid.
gcloud_login() {
    if [[ ! -f /private/artifact-bucket-key.json ]]; then
        echo "Could not find /private/artifact-bucket-key.json required file"
        exit 1
    fi
    gcloud auth activate-service-account --key-file=/private/artifact-bucket-key.json
}

# Create needed folders
mkdir -p /data/snapshot /data/node/logs

if [[ ! -f "/data/snapshot/megaeth-rpc-${CHAIN_VERSION_TAG}/${NETWORK}/environment.sh" ]]; then
    # Remove old versions
    rm -rf /data/snapshot/megaeth-rpc-v*

    gcloud_login
    echo "Downloading and extracting megaeth-rpc-${CHAIN_VERSION_TAG}.tar.gz ..."
    gcloud storage cp "gs://megaeth-public-node-packages/${CHAIN_VERSION_TAG}/megaeth-rpc-${CHAIN_VERSION_TAG}.tar.gz" /data/snapshot
    tar xf "/data/snapshot/megaeth-rpc-${CHAIN_VERSION_TAG}.tar.gz" -C /data/snapshot
    chmod +x "/data/snapshot/megaeth-rpc-${CHAIN_VERSION_TAG}/rpc-node-${CHAIN_VERSION_TAG}"
    rm "/data/snapshot/megaeth-rpc-${CHAIN_VERSION_TAG}.tar.gz"
else
    echo "No need to download megaeth-rpc-${CHAIN_VERSION_TAG}.tar.gz"
fi


# Initialize
if [[ ! -f /data/.initialized ]]; then
    echo "Initializing ..."
    gcloud_login

    # Download snapshot itself
    if [[ ! -f /data/.download_complete ]]; then
        echo "Downloading snapshot ..."
        gsutil -o GSUtil:resumable_tracker_dir=/data/.gsutil-tracker \
            cp gs://megaeth-public-mainnet-snapshots/archive-snapshot-7141079.tar /data/snapshot 2>&1 | tr '\r' '\n'
        echo "Downloading snapshot complete ..."
        touch /data/.download_complete
    else
        echo "No need to download snapshot"
    fi

    # Extract and remove snapshot file
    rm -rf /data/node/db
    tar -xvf /data/snapshot/archive-snapshot-7141079.tar -C /data/node
    echo "Done extraction"
    rm /data/snapshot/archive-snapshot-7141079.tar


    # Mark done initialized
    touch /data/.initialized
else
    echo "Already Initialized"
fi

# Setup env file
cp "/data/snapshot/megaeth-rpc-${CHAIN_VERSION_TAG}/${NETWORK}/environment.sh" /data/environment.sh

# Set KEY=VALUE in environment.sh, replacing an existing entry or appending one.
set_env() {
    local key="$1" value="$2"
    if grep -q "^${key}=" /data/environment.sh; then
        sed -i "s|^${key}=.*|${key}=${value}|" /data/environment.sh
    else
        echo "${key}=${value}" >> /data/environment.sh
    fi
}

set_env MEGARETH_BOOTSTRAP_POLICY "${MEGARETH_BOOTSTRAP_POLICY}"
set_env MEGARETH_ROLLUP_SEQUENCER "${MEGARETH_ROLLUP_SEQUENCER}"

# v2.3.2+: upstream peers are found through DNS, so the old sync nodes (trusted peers) are dropped.
# MEGARETH_RPC_MAX_SUBSCRIPTIONS_PER_CONNECTION is ignored from v2.3.2 on (renamed to ..._MAX_SUBS_PER_CONN).
sed -i '/^MEGARETH_TRUSTED_PEERS=/d; /^MEGARETH_RPC_MAX_SUBSCRIPTIONS_PER_CONNECTION=/d' /data/environment.sh

# Default the DNS discovery tree from NETWORK unless MEGARETH_DNS_LINK is set explicitly.
if [[ -z "${MEGARETH_DNS_LINK:-}" ]]; then
    case "${NETWORK}" in
        mainnet) MEGARETH_DNS_LINK="enrtree://ALZ6GOAYSEBVSTX34UYWXS5B2KYQVV53BNLJKJK4FZKJUQKOBEBX2@bootnodes.megaeth.com" ;;
        testnet) MEGARETH_DNS_LINK="enrtree://AOBXCBBDR5HNLGO6BOVKVHPD7EKZJ6M5DSK3DNFVHPA3PHSIZMPJK@bootnodes-testnet.megaeth.com" ;;
        *) echo "No default MEGARETH_DNS_LINK for NETWORK=${NETWORK}; set MEGARETH_DNS_LINK in .env"; exit 1 ;;
    esac
fi
set_env MEGARETH_DNS_LINK "${MEGARETH_DNS_LINK}"

set_env MEGARETH_RPC_MAX_SUBS_PER_CONN 1024
set_env MEGARETH_MAX_INBOUND_PEERS 200
set_env MEGARETH_TXPOOL_PENDING_MAX_SIZE 53
set_env MEGARETH_TXPOOL_QUEUED_MAX_SIZE 131
