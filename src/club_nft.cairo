/// Stark-Stakes FC — Club NFT v2
///
/// Users mint Club NFTs with a name and image URI.
/// Each club is tradable and earns 0.05% of the match pool when it wins.
///
/// XP and Level System:
///   Win  = 50 XP
///   Draw = 20 XP
///   Loss = 10 XP
///   Level threshold: level * 100 XP (level 1→2 needs 100, 2→3 needs 200, etc.)
///   Stat gain per level up: +2 to attack, +2 to defense, +2 to speed (capped at 100)
///   Multiple level-ups from a single XP award are possible.

use starknet::ContractAddress;

/// XP awarded for a win.
pub const XP_WIN: u32 = 50;
/// XP awarded for a draw.
pub const XP_DRAW: u32 = 20;
/// XP awarded for a loss.
pub const XP_LOSS: u32 = 10;

/// Full club profile including level, XP, and stats.
#[derive(Drop, Serde, Copy, starknet::Store)]
pub struct ClubProfile {
    pub name: felt252,
    pub image_uri: felt252,
    /// Current level, starts at 1.
    pub level: u8,
    /// Accumulated XP within the current level.
    pub xp: u32,
    /// Attack stat (0-100), starts at 50.
    pub attack: u8,
    /// Defense stat (0-100), starts at 50.
    pub defense: u8,
    /// Speed stat (0-100), starts at 50.
    pub speed: u8,
    pub wins: u32,
    pub losses: u32,
    pub draws: u32,
    pub total_matches: u32,
}

/// Legacy alias — kept for backward compatibility.
pub type ClubStats = ClubProfile;

#[starknet::interface]
pub trait IClubNFT<TContractState> {
    // ── Minting ──────────────────────────────────────────────────────────────

    /// Mint a new club NFT. Anyone can mint.
    /// Initializes club with level=1, xp=0, attack=50, defense=50, speed=50.
    fn mint_club(
        ref self: TContractState,
        to: ContractAddress,
        club_name: felt252,
        image_uri: felt252,
    ) -> u256;

    // ── Ownership ────────────────────────────────────────────────────────────

    /// Transfer club to another address.
    fn transfer_club(ref self: TContractState, to: ContractAddress, token_id: u256);

    /// Read ownership.
    fn owner_of(self: @TContractState, token_id: u256) -> ContractAddress;

    // ── Metadata / Stats ─────────────────────────────────────────────────────

    fn get_club_name(self: @TContractState, token_id: u256) -> felt252;
    fn get_club_image(self: @TContractState, token_id: u256) -> felt252;

    /// Returns the full ClubProfile for a given token.
    fn get_club_profile(self: @TContractState, token_id: u256) -> ClubProfile;

    /// Alias for get_club_profile (backward compatibility).
    fn get_club_stats(self: @TContractState, token_id: u256) -> ClubProfile;

    /// Returns the attack stat for a given token.
    fn get_attack(self: @TContractState, token_id: u256) -> u8;

    /// Returns the defense stat for a given token.
    fn get_defense(self: @TContractState, token_id: u256) -> u8;

    // ── Record Results ────────────────────────────────────────────────────────

    /// Record a match result. Awards XP and triggers level-up if threshold met.
    /// Called by the match contract (or admin in tests).
    fn record_result(ref self: TContractState, token_id: u256, won: bool, draw: bool);

    // ── Admin ─────────────────────────────────────────────────────────────────

    /// Set the match contract address (only admin).
    fn set_match_contract(ref self: TContractState, match_contract: ContractAddress);

    fn get_next_token_id(self: @TContractState) -> u256;
}

#[starknet::contract]
pub mod ClubNFT {
    use super::{ClubProfile, ContractAddress, XP_WIN, XP_DRAW, XP_LOSS};
    use starknet::get_caller_address;
    use starknet::storage::{
        StoragePointerReadAccess, StoragePointerWriteAccess, Map, StorageMapReadAccess,
        StorageMapWriteAccess,
    };
    use core::num::traits::Zero;

    #[storage]
    struct Storage {
        owners: Map<u256, ContractAddress>,
        balances: Map<ContractAddress, u256>,
        /// Full club profile (includes name, image, level, xp, stats, record).
        club_profiles: Map<u256, ClubProfile>,
        next_token_id: u256,
        admin: ContractAddress,
        match_contract: ContractAddress,
    }

    #[event]
    #[derive(Drop, starknet::Event)]
    pub enum Event {
        ClubMinted: ClubMinted,
        ClubTransferred: ClubTransferred,
        LevelUp: LevelUp,
    }

    #[derive(Drop, starknet::Event)]
    pub struct ClubMinted {
        #[key]
        pub token_id: u256,
        pub owner: ContractAddress,
        pub club_name: felt252,
        pub image_uri: felt252,
    }

    #[derive(Drop, starknet::Event)]
    pub struct ClubTransferred {
        #[key]
        pub token_id: u256,
        pub from: ContractAddress,
        pub to: ContractAddress,
    }

    #[derive(Drop, starknet::Event)]
    pub struct LevelUp {
        #[key]
        pub token_id: u256,
        pub new_level: u8,
        pub attack: u8,
        pub defense: u8,
        pub speed: u8,
    }

    #[constructor]
    fn constructor(ref self: ContractState, admin: ContractAddress) {
        self.admin.write(admin);
        self.next_token_id.write(1);
    }

    #[abi(embed_v0)]
    impl ClubNFTImpl of super::IClubNFT<ContractState> {
        fn mint_club(
            ref self: ContractState,
            to: ContractAddress,
            club_name: felt252,
            image_uri: felt252,
        ) -> u256 {
            assert(!to.is_zero(), 'Invalid recipient');
            assert(club_name != 0, 'Club name required');

            let token_id = self.next_token_id.read();

            self.owners.write(token_id, to);

            // Initialize ClubProfile with default values
            let profile = ClubProfile {
                name: club_name,
                image_uri: image_uri,
                level: 1,
                xp: 0,
                attack: 50,
                defense: 50,
                speed: 50,
                wins: 0,
                losses: 0,
                draws: 0,
                total_matches: 0,
            };
            self.club_profiles.write(token_id, profile);

            let bal = self.balances.read(to);
            self.balances.write(to, bal + 1);

            self.next_token_id.write(token_id + 1);

            self.emit(ClubMinted { token_id, owner: to, club_name, image_uri });

            token_id
        }

        fn transfer_club(ref self: ContractState, to: ContractAddress, token_id: u256) {
            let caller = get_caller_address();
            let owner = self.owners.read(token_id);
            assert(caller == owner, 'Not the owner');
            assert(!to.is_zero(), 'Invalid recipient');

            self.owners.write(token_id, to);

            let from_bal = self.balances.read(owner);
            self.balances.write(owner, from_bal - 1);
            let to_bal = self.balances.read(to);
            self.balances.write(to, to_bal + 1);

            self.emit(ClubTransferred { token_id, from: owner, to });
        }

        fn owner_of(self: @ContractState, token_id: u256) -> ContractAddress {
            let owner = self.owners.read(token_id);
            assert(!owner.is_zero(), 'Token does not exist');
            owner
        }

        fn get_club_name(self: @ContractState, token_id: u256) -> felt252 {
            self.club_profiles.read(token_id).name
        }

        fn get_club_image(self: @ContractState, token_id: u256) -> felt252 {
            self.club_profiles.read(token_id).image_uri
        }

        fn get_club_profile(self: @ContractState, token_id: u256) -> ClubProfile {
            self.club_profiles.read(token_id)
        }

        fn get_club_stats(self: @ContractState, token_id: u256) -> ClubProfile {
            // Alias for get_club_profile
            self.club_profiles.read(token_id)
        }

        fn get_attack(self: @ContractState, token_id: u256) -> u8 {
            self.club_profiles.read(token_id).attack
        }

        fn get_defense(self: @ContractState, token_id: u256) -> u8 {
            self.club_profiles.read(token_id).defense
        }

        fn record_result(ref self: ContractState, token_id: u256, won: bool, draw: bool) {
            let caller = get_caller_address();
            let mc = self.match_contract.read();
            assert(caller == mc || caller == self.admin.read(), 'Unauthorized');

            let mut p = self.club_profiles.read(token_id);
            p.total_matches += 1;

            // Determine XP award
            let xp_gain: u32 = if draw {
                p.draws += 1;
                XP_DRAW
            } else if won {
                p.wins += 1;
                XP_WIN
            } else {
                p.losses += 1;
                XP_LOSS
            };

            // Apply XP and handle level-ups
            p = self._apply_xp(p, xp_gain, token_id);

            self.club_profiles.write(token_id, p);
        }

        fn set_match_contract(ref self: ContractState, match_contract: ContractAddress) {
            let caller = get_caller_address();
            assert(caller == self.admin.read(), 'Only admin');
            self.match_contract.write(match_contract);
        }

        fn get_next_token_id(self: @ContractState) -> u256 {
            self.next_token_id.read()
        }
    }

    #[generate_trait]
    impl InternalImpl of InternalTrait {
        /// Apply XP to a club profile and handle any resulting level-ups.
        ///
        /// Level-up threshold: level * 100 XP
        ///   e.g. level 1 → 2 requires 100 XP
        ///        level 2 → 3 requires 200 XP, etc.
        ///
        /// On level-up:
        ///   - level += 1
        ///   - xp -= threshold (carry over remainder, do NOT reset to 0)
        ///   - attack  = min(attack  + 2, 100)
        ///   - defense = min(defense + 2, 100)
        ///   - speed   = min(speed   + 2, 100)
        ///
        /// Multiple level-ups can occur from a single XP award (loop until done).
        fn _apply_xp(
            ref self: ContractState,
            mut p: ClubProfile,
            xp_gain: u32,
            token_id: u256,
        ) -> ClubProfile {
            p.xp += xp_gain;

            // Loop: level up as many times as the XP allows
            loop {
                let threshold: u32 = p.level.into() * 100;
                if p.xp < threshold {
                    break;
                }
                // Subtract threshold (carry over remainder)
                p.xp -= threshold;
                p.level += 1;

                // Apply stat gains, capped at 100
                if p.attack <= 98 {
                    p.attack += 2;
                } else {
                    p.attack = 100;
                }
                if p.defense <= 98 {
                    p.defense += 2;
                } else {
                    p.defense = 100;
                }
                if p.speed <= 98 {
                    p.speed += 2;
                } else {
                    p.speed = 100;
                }

                self.emit(LevelUp {
                    token_id,
                    new_level: p.level,
                    attack: p.attack,
                    defense: p.defense,
                    speed: p.speed,
                });
            };

            p
        }
    }
}
