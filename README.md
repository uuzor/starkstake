# Stark-Stakes FC ⚽🔐

> **RE{DEFINE} Starknet Hackathon 2026** — Bitcoin Track + Privacy Track

A decentralized sports league powered by **stBTC**. We redefine ownership by turning sports clubs into **Revenue-Generating NFTs** with a **ZK-Commitment privacy layer** for fair, front-run-proof betting.

---

## 🏗️ Architecture

```
phantasma/
├── src/
│   ├── lib.cairo          # Module exports
│   ├── club_nft.cairo     # Club NFT contract (ERC-721-like)
│   └── betting.cairo      # Betting pool with secret randomness
└── tests/
    └── test_contract.cairo  # 14 integration tests (all passing)
```

---

## 📦 Contracts

### `ClubNFT` — [`phantasma/src/club_nft.cairo`](src/club_nft.cairo)

Each club is an NFT with on-chain stats and a **passive royalty income stream**.

| Feature | Description |
|---|---|
| `mint_club(to, name, attack, defense, speed)` | Admin mints a club NFT with stats (1–100) |
| `transfer_club(to, token_id)` | Owner transfers their club |
| `owner_of(token_id)` | Returns current club owner |
| `get_club_stats(token_id)` | Returns `ClubStats` (name, ATK, DEF, SPD, W/L/D record) |
| `add_royalty(token_id, amount)` | Called by betting contract to credit royalties |
| `get_claimable_royalties(token_id)` | View unclaimed royalties |
| `claim_royalties(token_id)` | Owner withdraws accumulated stBTC royalties |
| `add_betting_volume(token_id, amount)` | Tracks total betting volume (NFT yield signal) |
| `update_match_result(token_id, won, draw)` | Updates W/L/D record |

**Club NFT as a Financial Instrument:**
- High betting volume → high royalty yield → high NFT resale value
- Club owners are "Landlords" of the betting pool — passive income without playing

---

### `Betting` — [`phantasma/src/betting.cairo`](src/betting.cairo)

Betting pool with **ZK-Commitment secret randomness** and **0.5% royalty distribution**.

#### Fee Structure
| Fee | Rate | Recipient |
|---|---|---|
| Club Royalty | 0.5% (50 bps) | Club NFT owner (paid immediately) |
| Platform Fee | 1.0% (100 bps) | Protocol treasury |
| Net Bet | 98.5% | Winner's pool |

#### Privacy Architecture: One-Shot Secret Bet

```
Browser                          Starknet
  │                                 │
  │  1. Generate secret seed S      │
  │  2. commitment = Poseidon(S, N) │
  │  3. encrypt(S, platform_pubkey) │
  │                                 │
  │──── place_bet(commitment, ─────►│  Stores commitment + encrypted_seed
  │     encrypted_seed, amount) ────│  Pays royalty immediately
  │                                 │  Locks net bet in pool
  │                                 │
  │         [Deadline passes]       │
  │                                 │
  │  Platform decrypts all seeds    │
  │──── reveal_and_resolve( ───────►│  Verifies: Poseidon(S, N) == commitment
  │     bettors, seeds, nonces) ────│  Combines seeds → final entropy
  │                                 │  Determines winner via entropy
  │                                 │
  │──── claim_winnings(match_id) ──►│  Proportional payout to winners
```

**Why this is trustless:**
- Users commit to their entropy *before* the deadline — no front-running
- Platform cannot change seeds — each seed is bound to its on-chain commitment
- `reveal_and_resolve` verifies `Poseidon(seed, nonce) == commitment` for every bettor
- If any seed doesn't match, the transaction reverts

#### Match Lifecycle

```
create_match() → BettingOpen
                     │
              place_bet() × N
                     │
             close_betting() → BettingClosed
                     │
          reveal_and_resolve() → Resolved
                     │
             claim_winnings()
```

#### Winner Determination

The final entropy is computed as:
```
entropy = Poseidon(seed_1, seed_2, ..., seed_n)
winner  = if entropy % 2 == 0 → Home else Away
```

In production, this can be weighted by club stats (ATK/DEF/SPD) for a more realistic simulation.

---

## 🧪 Tests

All **14 tests pass** with `snforge test`:

| Test | Description |
|---|---|
| `test_mint_club_success` | Mint a club, verify stats and ownership |
| `test_mint_multiple_clubs` | Sequential token IDs |
| `test_mint_non_admin_fails` | Access control |
| `test_transfer_club` | Ownership transfer |
| `test_transfer_not_owner_fails` | Transfer guard |
| `test_add_royalty_and_claimable` | Royalty accounting |
| `test_update_match_result` | W/L/D record tracking |
| `test_create_match` | Match creation |
| `test_place_bet_home` | Home bet with commitment, fee deduction |
| `test_place_bet_away` | Away bet with commitment |
| `test_double_bet_fails` | One bet per match per address |
| `test_reveal_and_resolve_with_commitment_verification` | Full ZK-commitment flow |
| `test_reveal_wrong_seed_fails` | Commitment binding — cheating prevention |
| `test_platform_fees_accumulate` | Fee accounting |

```bash
cd phantasma
snforge test
# Tests: 14 passed, 0 failed
```

---

## 🚀 Deployment

```bash
# Build
cd phantasma
scarb build

# Deploy ClubNFT
sncast deploy --contract-name ClubNFT \
  --constructor-calldata <admin_address> <stbtc_address>

# Deploy Betting
sncast deploy --contract-name Betting \
  --constructor-calldata <admin_address> <club_nft_address> <stbtc_address>

# Link contracts
sncast invoke --contract-address <club_nft_addr> \
  --function set_betting_contract \
  --calldata <betting_addr>
```

---

## 🔮 Roadmap

- [ ] **Noir ZK Verifier**: Replace Poseidon commitment with full Noir circuit + Cairo verifier for browser-side ZK proofs
- [ ] **Club Stats Weighted Outcomes**: Use ATK/DEF/SPD in entropy calculation for realistic match simulation
- [ ] **stBTC Yield "Double Dip"**: Integrate Babylon/Lombard yield oracle — locked bets earn 3-5% APY split between winners and club owners
- [ ] **Anonymous Club Ownership**: Nullifier pattern (Tornado Cash-style) to hide which wallet receives royalties
- [ ] **Tournament Mode**: Multi-match league brackets with accumulated prize pools
- [ ] **Frontend Match Center**: React/Next.js UI with live pool visualization and one-click betting

---

## 🏆 Hackathon Tracks

**Bitcoin Track**: stBTC is the native currency — Bitcoin powers a complex gaming economy on Starknet, proving BTC can do more than sit in a vault.

**Privacy Track**: ZK-Commitment scheme ensures:
- No front-running (seed hidden until deadline)
- No house cheating (commitment binds the seed on-chain)
- One-click UX (no reveal transaction needed)
- Extensible to full Noir proofs for browser-side ZK

---

*Built for RE{DEFINE} Starknet Hackathon 2026*
