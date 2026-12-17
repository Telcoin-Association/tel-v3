# Adiri (Telcoin Network testnet) bootstrap

One-time infrastructure bootstrap for chain 2017 before the Safe-based
deployment pipeline can run there. Adiri ships Safe v1.4.1 singleton + proxy
factory in genesis but lacks CreateX, MultiSendCallOnly, and (crucially) the
Safe Transaction Service — see `docs/notes/adiri-deployment.md` (local, not
committed) for the full recon.

All bootstrap steps are broadcast from a plain **EOA** — our deployer Safe
doesn't exist on Adiri until step 2 recreates it, and none of these steps'
resulting addresses depend on who broadcasts them (CreateX's address is bound
to the presigned deployer key, the Safe's to factory+initializer+saltNonce,
MultiSendCallOnly's to Nick's-factory CREATE2). Only the protocol deployments
that come *after* bootstrap (NativeBridge etc.) must go through the replayed
Safe, because the CreateX salt guard binds addresses to it.

Order:

1. `0-deploy-createx.sh` — publishes pcaversaccio's presigned pre-EIP-155 tx
   (vendored in `presigned-createx-gaslimit-3000000.txt`, source:
   [pcaversaccio/createx](https://github.com/pcaversaccio/createx/blob/main/scripts/presigned-createx-deployment-transactions/signed_serialised_transaction_gaslimit_3000000_.json))
   to place CreateX at the canonical `0xba5Ed099633D3B313e4D5F7bdc1305d3c28ba5Ed`.
   Requires the deployer EOA `0xeD456e05CaAb11d66C4c797dD6c1D6f9A7F352b5` to be
   pre-funded with 0.3 TEL. Idempotent; verifies the runtime codehash against
   the Ethereum mainnet deployment
   (`0xbd8a7ea8cfca7b4e5f5041d7d4b17bc317c5ce42cfbc42066a00cf26b43eb53f`).
2. `1_DeployMultiSendCallOnly.s.sol` — HISTORICAL. Executed from the genesis governance Safe
   before Adiri had the canonical Safe v1.4.1 contracts. No longer needed.
3. `2_DeployNativeBridge.s.sol` — deploys NativeBridge from the deployer Safe
   `0x6012dBcb…eB03` (now live on Adiri, same owners/threshold as every other chain) at the
   shared `0x6A7E…6a7e` address, grants pause roles, peers Ethereum Sepolia and pins the
   LayerZero config. Uses `script/utils/SafeLocal.s.sol` (`simulate()` / `show()` /
   `approve()` / `execute()`), since Adiri has no Safe Transaction Service. Each approving
   owner needs a little TEL on Adiri for the `approveHash` transaction.
4. `script/testnet/write/ConfigureAdiriLane.s.sol` — the Ethereum Sepolia side of the lane
   (normal Safe Transaction Service flow).

Per the CreateX README, after a successful deploy we should open a PR against
pcaversaccio/createx adding Adiri to `deployments/deployments.json`.
