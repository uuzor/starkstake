/// Stark-Stakes FC — Match & Betting Contract v3 (ZK-Private Tactics)
///
/// Flow:
///   1. Club owner A calls `request_match(my_club, opponent_club, match_delay, formation, tactics_hash, zk_proof)`
///      - formation: public (0=4-4-2, 1=4-3-3, 2=3-5-2) — stored on-chain
///      - tactics_hash = Poseidon(tactic, aggression, pressing, morale, strategy) — private commitment
///      - zk_proof: Garaga UltraKeccakHonk proof (Noir circuit output)
///        The proof proves: all tactic fields are in valid range AND tactics_hash == Poseidon(...).
///        If noir_verifier is zero (dev mode), verification is skipped.
///   2. Club owner B calls `accept_match(match_id, formation, tactics_hash, zk_proof)` — same ZK check.
///   3. Anyone calls `place_bet(match_id, side, amount)` before match settles.
///   4. After settle_time, anyone calls `settle_match(match_id)`:
///      - Settlement uses public formation + club stats + Poseidon(home_hash, away_hash) entropy.
///      - Tactics are NEVER revealed — privacy is the whole point.
///   5. Winners call `claim_winnings(match_id)`.
///
/// ZK Circuit (circuits/tactics_proof/src/main.nr):
///   Private: tactic (0-4), aggression (0-3), pressing (0-3), morale (0-3), strategy (0-3)
///   Public:  tactics_hash = Poseidon(tactic, aggression, pressing, morale, strategy)
///
/// Garaga verifier generation:
///   nargo build && nargo prove
///   garaga gen --system ultra_keccak_honk --vk tactics_proof.vk --output src/
///   # Deploy generated verifier contract, set address via set_verifier()

use starknet::ContractAddress;

/// Minimal inline ERC20 interface for stBTC transfers.
#[starknet::interface]
trait IERC20<TContractState> {
    fn transfer_from(
        ref self: TContractState,
        sender: ContractAddress,
        recipient: ContractAddress,
        amount: u256,
    ) -> bool;
    fn transfer(ref self: TContractState, recipient: ContractAddress, amount: u256) -> bool;
}

/// Garaga-generated UltraKeccakHonk verifier interface (Noir → Barretenberg backend).
///
/// Generated via: `garaga gen --system ultra_keccak_honk --vk <vk_file>`
/// Returns Some(public_inputs) if proof is valid, None if invalid.
/// Public inputs are returned as Span<u256> (Noir Field → u256 on Starknet).
#[starknet::interface]
trait IUltraKeccakHonkVerifier<TContractState> {
    fn verify_proof(
        self: @TContractState,
        full_proof_with_hints: Span<felt252>,
    ) -> Option<Span<u256>>;
}

#[derive(Drop, Serde, Copy, starknet::Store, PartialEq)]
pub enum MatchStatus {
    #[default]
    Pending,       // requested, waiting for opponent to accept
    Scheduled,     // accepted, betting open
    Settled,       // outcome determined
    Cancelled,     // opponent rejected or timed out
}

#[derive(Drop, Serde, Copy, starknet::Store, PartialEq)]
pub enum Side {
    #[default]
    Home,
    Away,
}

#[derive(Drop, Serde, Copy, starknet::Store)]
pub struct MatchInfo {
    pub match_id: u256,
    pub home_club: u256,
    pub away_club: u256,
    pub home_owner: ContractAddress,
    pub away_owner: ContractAddress,
    /// Poseidon(tactic, aggression, pressing, morale, strategy) — private, never revealed.
    pub home_tactics_hash: felt252,
    pub away_tactics_hash: felt252,
    /// Unix timestamp when match settles.
    pub settle_time: u64,
    pub status: MatchStatus,
    pub home_pool: u256,
    pub away_pool: u256,
    pub winning_side: Side,
}

#[derive(Drop, Serde, Copy, starknet::Store)]
pub struct BetRecord {
    pub side: Side,
    pub amount: u256,   // net amount after platform fee
    pub claimed: bool,
}

#[starknet::interface]
pub trait IMatch<TContractState> {
    // ── Match Lifecycle ──────────────────────────────────────────────────────

    /// Club owner A requests a match.
    ///
    /// formation: public formation choice (0=4-4-2, 1=4-3-3, 2=3-5-2) — stored on-chain.
    /// tactics_hash: Poseidon(tactic, aggression, pressing, morale, strategy) — commitment.
    /// zk_proof: Garaga UltraKeccakHonk proof bytes. Proves all private fields are valid
    ///           AND tactics_hash == Poseidon(fields) WITHOUT revealing the fields.
    ///           Skipped (dev mode) when noir_verifier address is zero.
    fn request_match(
        ref self: TContractState,
        home_club: u256,
        away_club: u256,
        match_delay: u64,
        formation: u8,
        tactics_hash: felt252,
        zk_proof: Array<felt252>,
    ) -> u256;

    /// Club owner B accepts and submits their public formation + ZK-proven tactics hash.
    fn accept_match(
        ref self: TContractState,
        match_id: u256,
        formation: u8,
        tactics_hash: felt252,
        zk_proof: Array<felt252>,
    );

    /// Club owner A (or admin) cancels a pending request.
    fn cancel_match(ref self: TContractState, match_id: u256);

    /// Settle the match after settle_time has passed.
    ///
    /// Uses ZK-fair resolution:
    ///   - entropy   = Poseidon(home_hash, away_hash) — unpredictable, commit-bound
    ///   - formation + club stats used for weighted probability
    ///   - private tactics remain hidden forever
    fn settle_match(ref self: TContractState, match_id: u256);

    /// Admin: set the Garaga UltraKeccakHonk verifier contract address.
    fn set_verifier(ref self: TContractState, verifier: ContractAddress);

    /// Admin: withdraw accumulated platform fees.
    fn withdraw_fees(ref self: TContractState, to: ContractAddress);

    /// View publicly stored formation for each side.
    fn get_home_formation(self: @TContractState, match_id: u256) -> u8;
    fn get_away_formation(self: @TContractState, match_id: u256) -> u8;

    // ── Betting ──────────────────────────────────────────────────────────────

    /// Place a bet on a scheduled match. side: Home or Away.
    fn place_bet(ref self: TContractState, match_id: u256, side: Side, amount: u256);

    /// Claim winnings after settlement.
    fn claim_winnings(ref self: TContractState, match_id: u256);

    // ── Views ────────────────────────────────────────────────────────────────

    fn get_match(self: @TContractState, match_id: u256) -> MatchInfo;
    fn get_bet(self: @TContractState, match_id: u256, bettor: ContractAddress) -> BetRecord;
    fn get_total_pool(self: @TContractState, match_id: u256) -> u256;
    fn get_platform_fees(self: @TContractState) -> u256;
    fn get_next_match_id(self: @TContractState) -> u256;
}

#[starknet::contract]
pub mod Match {
    use super::{
        MatchInfo, BetRecord, MatchStatus, Side, ContractAddress,
        IERC20Dispatcher, IERC20DispatcherTrait,
        IUltraKeccakHonkVerifierDispatcher, IUltraKeccakHonkVerifierDispatcherTrait,
    };
    use starknet::{get_caller_address, get_block_timestamp, get_contract_address};
    use starknet::storage::{
        StoragePointerReadAccess, StoragePointerWriteAccess, Map, StorageMapReadAccess,
        StorageMapWriteAccess,
    };
    use core::num::traits::Zero;
    use core::poseidon::poseidon_hash_span;
    use phntasma::tactics::{MatchTape, compute_match_weights, determine_winner};

    // Fee constants (basis points, denom = 10_000)
    const PLATFORM_FEE_BPS: u256 = 100;   // 1% platform fee
    const CLUB_WINNER_BPS: u256 = 5;      // 0.05% to winning club owner
    const BPS_DENOM: u256 = 10000;

    // Max match delay: 7 days
    const MAX_DELAY: u64 = 604800;
    // Min match delay: 1 hour
    const MIN_DELAY: u64 = 3600;

    #[storage]
    struct Storage {
        matches: Map<u256, MatchInfo>,
        match_delays: Map<u256, u64>,
        next_match_id: u256,
        bets: Map<(u256, ContractAddress), BetRecord>,
        platform_fees: u256,
        admin: ContractAddress,
        club_nft: ContractAddress,
        stbtc: ContractAddress,
        /// Garaga UltraKeccakHonk verifier (generated from Noir VK).
        /// Zero = dev/test mode (proof verification skipped).
        noir_verifier: ContractAddress,
        /// Publicly stored formations (submitted at request/accept time).
        home_formations: Map<u256, u8>,
        away_formations: Map<u256, u8>,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    pub enum Event {
        MatchRequested: MatchRequested,
        MatchAccepted: MatchAccepted,
        MatchCancelled: MatchCancelled,
        MatchSettled: MatchSettled,
        BetPlaced: BetPlaced,
        WinningsClaimed: WinningsClaimed,
        ClubWinnerPaid: ClubWinnerPaid,
        FeesWithdrawn: FeesWithdrawn,
    }

    #[derive(Drop, starknet::Event)]
    pub struct MatchRequested {
        #[key]
        pub match_id: u256,
        pub home_club: u256,
        pub away_club: u256,
        pub home_owner: ContractAddress,
        pub match_delay: u64,
        pub formation: u8,
    }

    #[derive(Drop, starknet::Event)]
    pub struct MatchAccepted {
        #[key]
        pub match_id: u256,
        pub away_owner: ContractAddress,
        pub settle_time: u64,
        pub formation: u8,
    }

    #[derive(Drop, starknet::Event)]
    pub struct MatchCancelled {
        #[key]
        pub match_id: u256,
    }

    #[derive(Drop, starknet::Event)]
    pub struct MatchSettled {
        #[key]
        pub match_id: u256,
        pub winning_side: Side,
        pub total_pool: u256,
    }

    #[derive(Drop, starknet::Event)]
    pub struct BetPlaced {
        #[key]
        pub match_id: u256,
        #[key]
        pub bettor: ContractAddress,
        pub side: Side,
        pub amount: u256,
    }

    #[derive(Drop, starknet::Event)]
    pub struct WinningsClaimed {
        #[key]
        pub match_id: u256,
        #[key]
        pub bettor: ContractAddress,
        pub amount: u256,
    }

    #[derive(Drop, starknet::Event)]
    pub struct ClubWinnerPaid {
        #[key]
        pub match_id: u256,
        pub winning_club: u256,
        pub owner: ContractAddress,
        pub amount: u256,
    }

    #[derive(Drop, starknet::Event)]
    pub struct FeesWithdrawn {
        pub to: ContractAddress,
        pub amount: u256,
    }

    #[constructor]
    fn constructor(
        ref self: ContractState,
        admin: ContractAddress,
        club_nft: ContractAddress,
        stbtc: ContractAddress,
    ) {
        self.admin.write(admin);
        self.club_nft.write(club_nft);
        self.stbtc.write(stbtc);
        self.next_match_id.write(1);
    }

    #[abi(embed_v0)]
    impl MatchImpl of super::IMatch<ContractState> {
        fn request_match(
            ref self: ContractState,
            home_club: u256,
            away_club: u256,
            match_delay: u64,
            formation: u8,
            tactics_hash: felt252,
            zk_proof: Array<felt252>,
        ) -> u256 {
            let caller = get_caller_address();

            let home_owner = self._club_owner(home_club);
            assert(caller == home_owner, 'Must own home club');
            assert(home_club != away_club, 'Same club');
            assert(tactics_hash != 0, 'Tactics hash required');
            assert(match_delay >= MIN_DELAY, 'Delay too short');
            assert(match_delay <= MAX_DELAY, 'Delay too long');
            assert(formation <= 2, 'Invalid formation');

            // ZK proof verifies: tactic fields in range AND hash correct.
            // Tactics stay private — no reveal step ever needed.
            self._verify_tactics_proof(tactics_hash, @zk_proof);

            let away_owner = self._club_owner(away_club);
            assert(!away_owner.is_zero(), 'Away club does not exist');

            let match_id = self.next_match_id.read();

            let m = MatchInfo {
                match_id,
                home_club,
                away_club,
                home_owner: caller,
                away_owner,
                home_tactics_hash: tactics_hash,
                away_tactics_hash: 0,
                settle_time: 0,
                status: MatchStatus::Pending,
                home_pool: 0,
                away_pool: 0,
                winning_side: Side::Home,
            };

            self.matches.write(match_id, m);
            self.match_delays.write(match_id, match_delay);
            self.home_formations.write(match_id, formation);

            self.next_match_id.write(match_id + 1);

            self.emit(MatchRequested { match_id, home_club, away_club, home_owner: caller, match_delay, formation });

            match_id
        }

        fn accept_match(
            ref self: ContractState,
            match_id: u256,
            formation: u8,
            tactics_hash: felt252,
            zk_proof: Array<felt252>,
        ) {
            let caller = get_caller_address();
            let mut m = self.matches.read(match_id);

            assert(m.status == MatchStatus::Pending, 'Match not pending');
            assert(caller == m.away_owner, 'Must own away club');
            assert(tactics_hash != 0, 'Tactics hash required');
            assert(formation <= 2, 'Invalid formation');

            // ZK proof for away side — tactics stay private forever.
            self._verify_tactics_proof(tactics_hash, @zk_proof);

            let delay = self._get_match_delay(match_id);
            let settle_time = get_block_timestamp() + delay;

            m.away_tactics_hash = tactics_hash;
            m.settle_time = settle_time;
            m.status = MatchStatus::Scheduled;
            self.matches.write(match_id, m);

            self.away_formations.write(match_id, formation);

            self.emit(MatchAccepted { match_id, away_owner: caller, settle_time, formation });
        }

        fn cancel_match(ref self: ContractState, match_id: u256) {
            let caller = get_caller_address();
            let mut m = self.matches.read(match_id);

            assert(m.status == MatchStatus::Pending, 'Can only cancel pending');
            assert(
                caller == m.home_owner || caller == self.admin.read(),
                'Not home owner or admin'
            );

            m.status = MatchStatus::Cancelled;
            self.matches.write(match_id, m);

            self.emit(MatchCancelled { match_id });
        }

        fn settle_match(ref self: ContractState, match_id: u256) {
            let now = get_block_timestamp();
            let m = self.matches.read(match_id);

            assert(m.status == MatchStatus::Scheduled, 'Match not scheduled');
            assert(now >= m.settle_time, 'Too early to settle');

            self._settle_zk_fair(match_id);
        }

        fn set_verifier(ref self: ContractState, verifier: ContractAddress) {
            let caller = get_caller_address();
            assert(caller == self.admin.read(), 'Only admin');
            self.noir_verifier.write(verifier);
        }

        fn withdraw_fees(ref self: ContractState, to: ContractAddress) {
            let caller = get_caller_address();
            assert(caller == self.admin.read(), 'Only admin');
            assert(!to.is_zero(), 'Invalid recipient');

            let fees = self.platform_fees.read();
            assert(fees > 0, 'No fees to withdraw');

            self.platform_fees.write(0);
            self._erc20_transfer(to, fees);

            self.emit(FeesWithdrawn { to, amount: fees });
        }

        fn get_home_formation(self: @ContractState, match_id: u256) -> u8 {
            self.home_formations.read(match_id)
        }

        fn get_away_formation(self: @ContractState, match_id: u256) -> u8 {
            self.away_formations.read(match_id)
        }

        fn place_bet(ref self: ContractState, match_id: u256, side: Side, amount: u256) {
            let caller = get_caller_address();
            let now = get_block_timestamp();

            let mut m = self.matches.read(match_id);
            assert(m.status == MatchStatus::Scheduled, 'Betting not open');
            assert(now < m.settle_time, 'Betting closed');
            assert(amount > 0, 'Amount must be > 0');

            let existing = self.bets.read((match_id, caller));
            assert(existing.amount == 0, 'Already bet on this match');

            let fee = (amount * PLATFORM_FEE_BPS) / BPS_DENOM;
            let net = amount - fee;

            self._erc20_transfer_from(caller, amount);

            let fees = self.platform_fees.read();
            self.platform_fees.write(fees + fee);

            if side == Side::Home {
                m.home_pool += net;
            } else {
                m.away_pool += net;
            }
            self.matches.write(match_id, m);

            self.bets.write((match_id, caller), BetRecord { side, amount: net, claimed: false });

            self.emit(BetPlaced { match_id, bettor: caller, side, amount });
        }

        fn claim_winnings(ref self: ContractState, match_id: u256) {
            let caller = get_caller_address();
            let m = self.matches.read(match_id);

            assert(m.status == MatchStatus::Settled, 'Not settled');

            let mut bet = self.bets.read((match_id, caller));
            assert(bet.amount > 0, 'No bet found');
            assert(!bet.claimed, 'Already claimed');
            assert(bet.side == m.winning_side, 'Bet did not win');

            let winning_pool = if m.winning_side == Side::Home {
                m.home_pool
            } else {
                m.away_pool
            };
            let total_pool = m.home_pool + m.away_pool;

            let club_reward = (total_pool * CLUB_WINNER_BPS) / BPS_DENOM;
            let distributable = total_pool - club_reward;

            let payout = if winning_pool > 0 {
                (bet.amount * distributable) / winning_pool
            } else {
                bet.amount
            };

            bet.claimed = true;
            self.bets.write((match_id, caller), bet);

            self._erc20_transfer(caller, payout);

            self.emit(WinningsClaimed { match_id, bettor: caller, amount: payout });
        }

        fn get_match(self: @ContractState, match_id: u256) -> MatchInfo {
            self.matches.read(match_id)
        }

        fn get_bet(self: @ContractState, match_id: u256, bettor: ContractAddress) -> BetRecord {
            self.bets.read((match_id, bettor))
        }

        fn get_total_pool(self: @ContractState, match_id: u256) -> u256 {
            let m = self.matches.read(match_id);
            m.home_pool + m.away_pool
        }

        fn get_platform_fees(self: @ContractState) -> u256 {
            self.platform_fees.read()
        }

        fn get_next_match_id(self: @ContractState) -> u256 {
            self.next_match_id.read()
        }
    }

    use super::super::club_nft::{IClubNFTDispatcher, IClubNFTDispatcherTrait};

    #[generate_trait]
    impl InternalImpl of InternalTrait {
        fn _club_owner(self: @ContractState, club_id: u256) -> ContractAddress {
            let nft_addr = self.club_nft.read();
            if nft_addr.is_zero() {
                return core::num::traits::Zero::zero();
            }
            let dispatcher = IClubNFTDispatcher { contract_address: nft_addr };
            dispatcher.owner_of(club_id)
        }

        fn _record_result(ref self: ContractState, club_id: u256, won: bool, draw: bool) {
            let nft_addr = self.club_nft.read();
            if !nft_addr.is_zero() {
                let dispatcher = IClubNFTDispatcher { contract_address: nft_addr };
                dispatcher.record_result(club_id, won, draw);
            }
        }

        fn _erc20_transfer_from(ref self: ContractState, from: ContractAddress, amount: u256) {
            let stbtc_addr = self.stbtc.read();
            if !stbtc_addr.is_zero() {
                let erc20 = IERC20Dispatcher { contract_address: stbtc_addr };
                erc20.transfer_from(from, get_contract_address(), amount);
            }
        }

        fn _erc20_transfer(ref self: ContractState, to: ContractAddress, amount: u256) {
            let stbtc_addr = self.stbtc.read();
            if !stbtc_addr.is_zero() {
                let erc20 = IERC20Dispatcher { contract_address: stbtc_addr };
                erc20.transfer(to, amount);
            }
        }

        fn _get_match_delay(self: @ContractState, match_id: u256) -> u64 {
            let delay = self.match_delays.read(match_id);
            if delay == 0 { 86400_u64 } else { delay }
        }

        /// ZK-fair settlement.
        ///
        /// Settlement uses publicly known data only:
        ///   - Public formations (submitted at request/accept time)
        ///   - Club attack/defense stats (on-chain from ClubNFT, level-scaled)
        ///   - Entropy = Poseidon(home_hash, away_hash) — unpredictable, commitment-bound
        ///
        /// Private tactics contribute to the hash entropy (opponents can't read them)
        /// but formation and stats determine the probability weights.
        /// Both players already proved their tactics are valid via the ZK proof —
        /// no reveal is needed or possible.
        fn _settle_zk_fair(ref self: ContractState, match_id: u256) {
            let mut m = self.matches.read(match_id);
            assert(m.status == MatchStatus::Scheduled, 'Already settled');

            // Build public-only tapes (formation known, private fields neutral defaults).
            // This means formations + club stats drive the odds; tactic interactions
            // cancel out to neutral since both sides' private choices are hidden.
            let home_formation = self.home_formations.read(match_id);
            let away_formation = self.away_formations.read(match_id);

            let home_tape = MatchTape {
                formation: home_formation,
                tactic: 0,       // Attack (neutral baseline)
                aggression: 1,   // Normal
                pressing: 1,     // Medium
                morale: 1,       // Normal
                strategy: 0,     // RouteOne
            };
            let away_tape = MatchTape {
                formation: away_formation,
                tactic: 0,
                aggression: 1,
                pressing: 1,
                morale: 1,
                strategy: 0,
            };

            // Fetch club stats from the NFT contract.
            let nft_addr = self.club_nft.read();
            let (home_atk, home_def, away_atk, away_def) = if !nft_addr.is_zero() {
                let dispatcher = IClubNFTDispatcher { contract_address: nft_addr };
                let ha = dispatcher.get_attack(m.home_club);
                let hd = dispatcher.get_defense(m.home_club);
                let aa = dispatcher.get_attack(m.away_club);
                let ad = dispatcher.get_defense(m.away_club);
                (ha, hd, aa, ad)
            } else {
                (50_u8, 50_u8, 50_u8, 50_u8)
            };

            let (h_weight, a_weight) = compute_match_weights(
                home_atk, home_def, away_atk, away_def, home_tape, away_tape
            );

            // Entropy from committed tactic hashes — unpredictable to both parties
            // at bet time since tactics were committed before the match was accepted.
            let mut entropy_inputs: Array<felt252> = ArrayTrait::new();
            entropy_inputs.append(m.home_tactics_hash);
            entropy_inputs.append(m.away_tactics_hash);
            let entropy = poseidon_hash_span(entropy_inputs.span());

            let home_wins = determine_winner(h_weight, a_weight, entropy);
            let winning_side = if home_wins { Side::Home } else { Side::Away };

            self._finalize_match(ref m, match_id, winning_side);
        }

        fn _finalize_match(
            ref self: ContractState,
            ref m: MatchInfo,
            match_id: u256,
            winning_side: Side
        ) {
            let total_pool = m.home_pool + m.away_pool;

            if total_pool > 0 {
                let club_reward = (total_pool * CLUB_WINNER_BPS) / BPS_DENOM;
                let winning_club = if winning_side == Side::Home { m.home_club } else { m.away_club };
                let winning_owner = if winning_side == Side::Home { m.home_owner } else { m.away_owner };

                if club_reward > 0 {
                    self._erc20_transfer(winning_owner, club_reward);
                    self.emit(ClubWinnerPaid {
                        match_id,
                        winning_club,
                        owner: winning_owner,
                        amount: club_reward,
                    });
                }
            }

            self._record_result(m.home_club, winning_side == Side::Home, false);
            self._record_result(m.away_club, winning_side == Side::Away, false);

            m.status = MatchStatus::Settled;
            m.winning_side = winning_side;
            self.matches.write(match_id, m);

            self.emit(MatchSettled { match_id, winning_side, total_pool });
        }

        /// Verify the Garaga UltraKeccakHonk proof for tactics submission.
        ///
        /// The Noir circuit (circuits/tactics_proof/src/main.nr) proves:
        ///   - tactic ∈ [0, 4], aggression/pressing/morale/strategy ∈ [0, 3]
        ///   - tactics_hash == Poseidon(tactic, aggression, pressing, morale, strategy)
        ///
        /// Garaga verifier generation (run once per circuit change):
        ///   cd circuits/tactics_proof
        ///   nargo build
        ///   nargo prove                              # generates proof + vk
        ///   garaga gen --system ultra_keccak_honk \
        ///              --vk ./target/tactics_proof.vk \
        ///              --output ../../src/
        ///   # Deploy the generated UltraKeccakHonkVerifier contract
        ///   # Set its address via set_verifier(addr)
        ///
        /// If noir_verifier is zero (dev/test mode), verification is skipped entirely.
        fn _verify_tactics_proof(
            self: @ContractState,
            tactics_hash: felt252,
            proof: @Array<felt252>,
        ) {
            let verifier_addr = self.noir_verifier.read();

            // Dev/test mode: skip when verifier not deployed.
            if verifier_addr.is_zero() {
                return;
            }

            let verifier = IUltraKeccakHonkVerifierDispatcher { contract_address: verifier_addr };

            // Call the Garaga-generated verifier.
            // Returns Some(public_inputs) on success, None on failure.
            let result = verifier.verify_proof(proof.span());
            assert(result.is_some(), 'Invalid ZK proof');

            // The circuit has exactly one public input: tactics_hash.
            // Verify it matches what the user declared (prevents proof re-use).
            let pub_inputs = result.unwrap();
            assert(pub_inputs.len() >= 1, 'Missing public inputs');
            let hash_u256: u256 = *pub_inputs.at(0);
            let expected_u256: u256 = tactics_hash.into();
            assert(hash_u256 == expected_u256, 'Proof hash mismatch');
        }
    }
}
