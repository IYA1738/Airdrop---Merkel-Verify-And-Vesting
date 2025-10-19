# 🪂 Airdrop System  
**Contracts:** `AirdropVesting.sol` · `MerkleAirdrop.sol`

---

A modular, gas-optimized airdrop vesting system.

- `MerkleAirdrop.sol` verifies user eligibility via Merkle proofs and records claims using a Yul-based bitmap.
- `AirdropVesting.sol` manages batch schedules, linear unlocks, and transfers tokens directly from the Vault.

---

**Features**
- Vault isolation (`safeTransferFrom`), no token custody in verification contract.  
- Yul-optimized bitmap & selector-only reverts for minimal gas.  
- Packed structs, SafeCast compression, and non-reentrant design.  
- Role-based access (`TEAM_ROLE`, `PAUSE_CONTROLLER_ROLE`, `GRANTOR_ROLE`).  
- Easily extendable to ZK or other verification layers.

---

**Architecture**
```text
Vault → AirdropVesting (grant & claim) → MerkleAirdrop (verify)
```

Vault Github repo: https://github.com/IYA1738/LYF-OFT-Vault

---