# Security of the TEL Bridge DVN Mesh

> Telcoin's LayerZero V2 security-stack configuration for the TEL omnichain bridge:
> what it is, why it is configured this way, and how to independently verify every claim
> in this document against the chain.
>
> Live on Ethereum, Base, and Polygon mainnet as of 2026-08-27. Last updated 2026-09-02.

---

## Executive summary

Every realized loss in LayerZero's history traces to **application-level security-stack
configuration** (most catastrophically single-verifier, 1-of-1 DVN setups) and not to a
compromise of the protocol's message-verification layer itself. LayerZero V2 deliberately
pushes verification policy to the application: an application's bridge is exactly as secure
as the Decentralized Verifier Network (DVN) quorum it configures.

The TEL bridge configures that quorum near the practical maximum:

- **5 independent DVN operators; 4 must agree on every message.** Three are *required* (LayerZero Labs, Canary, and Deutsche Telekom MMS, each of which must sign every message) and two are *optional* with a 1-of-2 threshold (Nethermind, FCAT/Fidelity).
- **Maximum achievable diversity** across verifier client implementations (2 distinct codebases), cloud infrastructure (4 independent providers, including one TEE-based and one non-US-hyperscaler), and operating entities (protocol team, crypto-native infrastructure firms, and two institutional/TradFi organizations).
- **No LayerZero defaults anywhere.** Message libraries are explicitly pinned, ULN configurations are explicitly set on all six pathways, source-chain confirmation depths are matched per chain (15 Ethereum / 10 Base / 120 Polygon), and execution gas is enforced.
- **Configuration changes require a hardware-wallet multisig** (Gnosis Safe). The
  "quietly downgraded to 1-of-1" failure mode that preceded the largest LayerZero-related
  loss is structurally unavailable here.
- The entire configuration is **on-chain and reproducible by anyone**; a verification
  appendix at the end of this document contains the exact commands.

An attacker who fully replicated the April 2026 Kelp DAO attack (the largest
LayerZero-related exploit to date, which required compromising exactly one verifier)
would obtain nothing against this configuration. Forging one TEL bridge message requires
simultaneously compromising three named organizations *and* a fourth from a further set of
two, across disjoint codebases, clouds, and jurisdictions, while also defeating
source-chain reorg margins.

---

## 1. Background: where LayerZero security actually lives

1. **The protocol layer**: immutable Endpoint contracts that route messages and enforce whatever verification policy the application configured. This layer has processed hundreds of millions of messages without a verification-layer compromise.
2. **The security stack**: the application-chosen set of DVNs (who must attest a message), thresholds (how many must agree), message libraries, confirmation depths, and executors. This is configured per application, per pathway, by the application's own governance.

The consequence cuts both ways. It means "LayerZero security" is not one thing; two
applications on the same protocol can have wildly different security postures. It also
means the historical record of "LayerZero attacks" must be read carefully: the record is a
record of *application configurations*, and it is the configuration layer this document
addresses.

## 2. Risk Assessment

### 2.1 Kelp DAO, April 2026 (~$292M): the canonical DVN-configuration failure

The largest LayerZero-related loss to date contained **zero code vulnerabilities**. Kelp's
OFT deployment used a **1-of-1 DVN configuration**: a single verifier, the LayerZero Labs
DVN. Attackers attributed to the Lazarus Group poisoned the RPC infrastructure that the
sole DVN used as its source of truth (while DDoSing its fallback), causing that one
verifier to attest to messages that never happened on the source chain. One compromised
verifier was, by configuration, sufficient. LayerZero's own incident response acknowledged
fault in permitting single-verifier setups for high-value applications and subsequently
**ended support for 1-of-1 configurations entirely**.

#### How does TEL address these failure points?

| Kelp failure mode | TEL bridge counter |
|---|---|
| Single verifier; one compromise = total compromise | 4-of-5 quorum across 5 independent operators |
| Sole verifier's *infrastructure* (RPC source-of-truth) was the entry point | Verifiers run 2 distinct client implementations against independent infrastructure on 4 different clouds; no shared source of truth |
| Config silently downgraded before the attack | Config changes gated by a hardware-wallet multisig; current state on-chain and monitorable by anyone |

### 2.2 The V1 era and the Uniswap Bridge Assessment Committee (2023)

Uniswap's Bridge Assessment Committee evaluated LayerZero **V1** in mid-2023 and concluded
it did "not currently satisfy" the requirements for Uniswap's cross-chain governance,
while noting it was "on a path to do so." The committee's substantive concerns were:

1. **The default configuration** concentrated trust in a 2-party Oracle + Relayer model
   effectively operated by related parties;
2. **Self-operating the alternative** (running your own Oracle/Relayer) demanded resources
   and operational risk most applications would not bear, so defaults would dominate in
   practice;
3. **Configuration mutability**: an application's security posture could be changed after
   deployment, so today's assessment might not describe tomorrow's deployment.

These were fair criticisms of V1's landscape, and they describe *precisely the failure
class* that later materialized at Kelp. They are also, point for point, the design inputs
for the TEL configuration:

| 2023 committee concern | What changed / how TEL's config answers it |
|---|---|
| Default 2-party verification, related operators | V2 replaced Oracle/Relayer with an open DVN marketplace of independent operators. TEL uses **no defaults**: five explicitly chosen DVNs from five unrelated organizations, 4-of-5 agreement required. |
| Running independent verification is impractical for apps | The DVN marketplace made independent verification a *selection* problem rather than an *operations* problem. TEL selects for maximum operator/client/cloud diversity (§3.2) at a per-message cost measured in fractions of a cent. |
| Config can change under an assessor's feet | TEL's security stack can only change via a hardware-wallet Gnosis Safe transaction, every parameter is on-chain-readable at any time (§5), and message libraries are explicitly pinned so LayerZero itself cannot alter the effective config by changing its defaults. |

The committee recommended reassessment as the configuration landscape matured. The
configuration described in this document is what that maturation produces when an
application takes the security stack seriously.

### 2.3 What has *not* happened

There is no known exploit of LayerZero's verification layer under a properly diversified
multi-DVN quorum. Every realized loss involved either a minimal verifier set, reliance on
defaults, application-contract bugs outside the messaging layer, or off-chain key/process
compromise. This is not an argument that the protocol is invulnerable; it is the
observation that **the attack surface that has actually been exercised is the one this
configuration is built to close.**

## 3. The TEL DVN mesh

### 3.1 Quorum structure

Every TEL bridge message, on every pathway, must be attested by:

- **All three required DVNs** (LayerZero Labs, Canary, Deutsche Telekom MMS), *and*
- **At least one of two optional DVNs**: Nethermind or FCAT (Fidelity Center for Applied
  Technology).

That is a **4-of-5 agreement rule**. All five DVNs verify and attest every message
(optional DVNs are not idle backups; "optional" governs only the acceptance threshold).
Formally: forging a message requires compromising LZ Labs ∧ Canary ∧ Deutsche Telekom ∧
(Nethermind ∨ FCAT). Halting the bridge (liveness failure, no fund risk) requires taking
any required DVN fully offline, and the response to a liveness failure is a pause and
reconfiguration through governance, never fund loss.

### 3.2 Why these five: diversity as the security property

A quorum of N verifiers running the same client on the same cloud is one bug or one
provider outage away from being a quorum of one. The mesh was selected to make correlated
compromise as expensive as the current DVN ecosystem allows:

| Provider | Role | Verifier client | Infrastructure | Entity type |
|---|---|---|---|---|
| LayerZero Labs | Required | Gasolina (TypeScript) | GCP | Protocol developer |
| Canary | Required | Custom (Go) | AWS Nitro **TEE**, EigenLayer restaking | Crypto-native infra |
| Deutsche Telekom MMS | Required | Gasolina | **Open Telekom Cloud** (EU, non-US-hyperscaler) | Institutional (€100B+ telecom) |
| Nethermind | Optional (1-of-2) | Gasolina | Multi-AZ hybrid, 24/7 SRE | Ethereum client developer |
| FCAT | Optional (1-of-2) | Gasolina | Fidelity infrastructure | Institutional (TradFi R&D) |

- **Client diversity:** two distinct verification codebases, with both represented inside
  the required set. A software vulnerability in any single DVN client cannot produce a
  false quorum: a Gasolina bug still leaves Canary's independent Go implementation as a
  required signer, and vice versa.
- **Cloud/infrastructure diversity:** GCP, AWS (TEE-attested), Open Telekom Cloud, and
  Fidelity/multi-AZ infrastructure. The Kelp attack vector, poisoning the infrastructure
  behind a verifier, must succeed four times against unrelated stacks, one of which
  performs verification inside hardware enclaves with cryptographic attestation.
- **Entity/jurisdiction diversity:** a US protocol team, independent crypto-native firms,
  a German telecommunications giant, and a US financial institution. No shared corporate
  parent, no shared security team, no single legal jurisdiction whose compulsion reaches
  a quorum.

### 3.3 Beyond DVNs: the rest of the stack is pinned too

DVN quorum is necessary but not sufficient; the surrounding parameters are part of the
security posture and none are left to defaults:

- **Message libraries explicitly pinned.** Send and receive libraries (ULN302) are set
  per pathway with `isDefault: false` on-chain. If LayerZero changes its default libraries
  or default security parameters tomorrow, nothing about the TEL bridge changes.
- **Source-chain confirmation depths matched to reorg risk.** DVNs must observe **15**
  confirmations for messages originating on Ethereum, **10** from Base, and **120** from
  Polygon (PoS reorg depth) before attesting. This matches LayerZero's own per-chain
  defaults, so the custom mesh differs from the battle-tested baseline only in *who
  verifies*, never in weaker reorg assumptions. Send-side and receive-side configurations
  are verified matched on all six pathways (a mismatch is a liveness bug and an asymmetric
  weakening is a safety bug; both are absent and independently checkable, see §5).
- **Enforced execution options.** 100k gas lzReceive enforcement on every pathway prevents
  under-gassed executions from creating stuck or replayable states.
- **Peer allow-listing.** Each bridge accepts messages only from its exact peer contracts
  (the same CREATE3-deployed address on every chain), set explicitly per pathway.

### 3.4 What an attacker must actually do

To mint unbacked TEL on any chain, an attacker must, within the same attack window:

1. Compromise the LayerZero Labs DVN (TypeScript client, GCP), **and**
2. Compromise the Canary DVN (Go client, inside AWS Nitro enclaves with attestation,
   slashable EigenLayer stake), **and**
3. Compromise the Deutsche Telekom MMS DVN (Gasolina client, EU telecom cloud), **and**
4. Compromise Nethermind **or** FCAT (two further unrelated stacks), **and**
5. Sustain the forged view past per-chain confirmation depths, **and**
6. Do all of this against monitored, pausable contracts.

For calibration: the largest LayerZero-related exploit in history achieved step 1 alone.
Against this configuration, step 1 alone yields nothing.

## 4. Cost of security

All five DVNs attest every message; total DVN fees are approximately **$0.016 per
message** at current rates. The marginal cost of the maximum-security configuration over a
minimal one is economically irrelevant next to bridged value, which is why the
configuration errs on the side of required-set size and diversity. The real trade-off is
liveness (three required signers means three parties who can stall the bridge), an
acceptable one: a stalled bridge holds funds safely and is recoverable by governance; a
forged message is not.

## 5. Verify everything yourself

No claim above requires trusting this document. The complete effective configuration is
on-chain. Substituting any RPC for the chains in question:

```bash
BRIDGE=0x6A7E6616653e84eee0c70257eC2E3d79A4476a7e   # TelcoinBridge, same address on eth/base/polygon
ULN_SIG='getUlnConfig(address,uint32)((uint64,uint8,uint8,uint8,address[],address[]))'

# Effective ULN config for any pathway, e.g. on Ethereum for messages FROM Polygon (EID 30109):
cast call 0xc02Ab410f0734EFa3F14628780e6e695156024C2 $ULN_SIG $BRIDGE 30109 --rpc-url $ETH_RPC
#   -> (120, 3, 2, 1, [required DVNs...], [optional DVNs...])
#      120 = Polygon-source confirmations; 3 required; 2 optional; threshold 1

# Libraries pinned (second return value false = NOT on LayerZero defaults):
cast call 0x1a44076050125825900e736c501f859c50fE728c \
  "getReceiveLibrary(address,uint32)(address,bool)" $BRIDGE 30109 --rpc-url $ETH_RPC

# Enforced execution options per pathway:
cast call $BRIDGE "combineOptions(uint32,uint16,bytes)(bytes)" 30109 1 0x --rpc-url $ETH_RPC
```

DVN addresses per chain, verifiable against the LayerZero metadata registry
(`https://metadata.layerzero-api.com/v1/metadata/dvns`). Note these are the standard
messaging DVNs, not the lzRead variants:

| Provider | Ethereum | Base | Polygon |
|---|---|---|---|
| LayerZero Labs | `0x589dEDbD617e0CBcB916A9223F4d1300c294236b` | `0x9e059a54699a285714207b43B055483E78FAac25` | `0x23DE2FE932d9043291f870324B74F820e11dc81A` |
| Canary | `0xa4fE5A5B9A846458a70Cd0748228aED3bF65c2cd` | `0x554833698Ae0FB22ECC90B01222903fD62CA4B47` | `0x13feb7234Ff60A97af04477d6421415766753Ba3` |
| Deutsche Telekom | `0x373a6E5c0C4E89E24819f00AA37ea370917AAfF4` | `0xc2A0C36f5939A14966705c7Cec813163FaEEa1F0` | `0x5CcCb8DE6Cdba9D2Af9d84465653af7390FDf9Dd` |
| Nethermind | `0xa59BA433ac34D2927232918Ef5B2eaAfcF130BA5` | `0xcd37CA043f8479064e10635020c65FfC005d36f6` | `0x31F748a368a893Bdb5aBB67ec95F232507601A73` |
| FCAT | `0xc61aF5706b80Ca941a0aAb1C7B3D7a953E4dD8C4` | `0xEaE72C81F3FCe1313EeeE26717F42af91E178516` | `0x14206011d192E4F41D694d21ac599D0e88c2c12A` |

Post-deployment readback (2026-08-27) confirmed: all six pathways report
`(N_src_confirmations, 3, 2, 1, [3 required], [2 optional])` with send/receive
confirmations matched per source chain, all libraries pinned non-default, and identical
100k-gas enforced options.

## 6. Telcoin Network rollout

The same security posture extends to Telcoin Network: TN pathways launch with the same
quorum shape as the EVM-chain mesh (three required DVNs plus a 1-of-2 optional pair), and
at no point will a TN pathway run with a smaller or weaker quorum. The security-stack
configuration for TN pathways is verifiable through the identical on-chain interfaces
shown in §5 before any TN pathway carries third-party value, and any subsequent provider
changes go through the same Safe-gated process as any other configuration change.

## 7. Summary

The historical failure mode of LayerZero-integrated applications is real, specific, and
well-understood: minimal or default DVN configurations, changeable without ceremony. The
TEL bridge treats the security stack as the product: a 4-of-5 quorum across five unrelated
organizations, two client codebases, and four infrastructure providers; reorg-aware
confirmation depths; no defaults anywhere; hardware-wallet-multisig-gated change control;
and a fully public, continuously verifiable configuration. The attack that defines the
worst day in LayerZero's history required one compromised verifier. Against this
configuration, that is not an attack at all.

---

### Sources

- [UF Bridge Assessment Committee Results (Uniswap Governance)](https://gov.uniswap.org/t/uf-bridge-assessment-committee-results-framework-and-evaluations/21512)
- [Uniswap committee approves Wormhole and Axelar bridges (The Block)](https://www.theblock.co/amp/post/234981/uniswap-committee-approves-wormhole-and-axelar-bridges-for-cross-chain-deployments)
- [KelpDAO Incident Statement (LayerZero)](https://layerzero.network/blog/kelpdao-incident-statement)
- [LayerZero issues public apology for Kelp DAO exploit response, admits fault in single-verifier setup (The Block)](https://www.theblock.co/post/400629/layerzero-issues-public-apology-for-kelp-dao-exploit-response-admits-fault-in-single-verifier-setup)
- [LayerZero's incident report: Kelp downgraded from 2-of-2 to 1-of-1 DVN before exploit (The Defiant)](https://thedefiant.io/news/hacks/layerzero-s-incident-report-says-kelp-downgraded-from-2-of-2-to-1-of-1-before-usd292m-exploit)
- [$293M vanished, zero code vulnerabilities: DVN configuration blind spots (KuCoin News)](https://www.kucoin.com/news/flash/2-93-billion-lost-in-2026-s-largest-defi-hack-via-misconfigured-dvn)
- [LayerZero DVN addresses (metadata registry)](https://metadata.layerzero-api.com/v1/metadata/dvns)
