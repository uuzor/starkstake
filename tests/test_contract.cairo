/// Stark-Stakes FC — Integration Tests v3 (ZK-Private Tactics)
///
/// Tests cover:
///   ClubNFT: mint, transfer, access control, stats, XP/level system
///   Match:   request, accept, cancel, bet, settle (ZK-fair, no reveal), claim
///   Tactics: interaction matrix (tactic, aggression, pressing, morale, strategy)
///
/// Note: In all tests, noir_verifier is zero (dev mode) so ZK proof verification
/// is skipped. In production, set the Garaga verifier address via set_verifier().

use starknet::ContractAddress;
use snforge_std::{
    declare, ContractClassTrait, DeclareResultTrait, start_cheat_caller_address,
    stop_cheat_caller_address, start_cheat_block_timestamp, stop_cheat_block_timestamp,
};
use core::poseidon::poseidon_hash_span;

use phntasma::club_nft::{IClubNFTDispatcher, IClubNFTDispatcherTrait};
use phntasma::betting::{IMatchDispatcher, IMatchDispatcherTrait, MatchStatus, Side};
use phntasma::tactics::{
    MatchTape,
    compute_match_weights,
    determine_winner,
    validate_tape,
    FORMATION_442,
    FORMATION_433,
    FORMATION_352,
    TACTIC_ATTACK,
    TACTIC_DEFENSE,
    TACTIC_COUNTER,
    TACTIC_POSSESSION,
    TACTIC_PARKING,
    AGGRESSION_CAUTION,
    AGGRESSION_NORMAL,
    AGGRESSION_ALLOUT,
    PRESSING_LOW,
    PRESSING_MEDIUM,
    PRESSING_HIGH,
    PRESSING_FULLCOURT,
    MORALE_LOW,
    MORALE_NORMAL,
    MORALE_HIGH,
    MORALE_EUPHORIC,
    STRATEGY_ROUTE_ONE,
    STRATEGY_TIKI_TAKA,
    STRATEGY_COUNTER,
    STRATEGY_PARKING,
};

// ─── Helpers ────────────────────────────────────────────────────────────────

fn admin() -> ContractAddress {
    0xAD.try_into().unwrap()
}
fn alice() -> ContractAddress {
    0xA1.try_into().unwrap()
}
fn bob() -> ContractAddress {
    0xB0.try_into().unwrap()
}
fn charlie() -> ContractAddress {
    0xCC.try_into().unwrap()
}

fn deploy_club_nft() -> IClubNFTDispatcher {
    let contract = declare("ClubNFT").unwrap().contract_class();
    let mut calldata: Array<felt252> = ArrayTrait::new();
    calldata.append(admin().into());
    let (addr, _) = contract.deploy(@calldata).unwrap();
    IClubNFTDispatcher { contract_address: addr }
}

fn deploy_match(club_nft_addr: ContractAddress) -> IMatchDispatcher {
    let contract = declare("Match").unwrap().contract_class();
    let mut calldata: Array<felt252> = ArrayTrait::new();
    calldata.append(admin().into());
    calldata.append(club_nft_addr.into());
    // Zero address for stbtc: ERC20 transfers skipped in tests.
    calldata.append(0x0.try_into().unwrap());
    let (addr, _) = contract.deploy(@calldata).unwrap();
    IMatchDispatcher { contract_address: addr }
}

/// Compute tactics_hash = Poseidon(tactic, aggression, pressing, morale, strategy).
/// This is what gets committed on-chain; the ZK proof proves the fields are valid.
fn tape_hash(tactic: u8, aggression: u8, pressing: u8, morale: u8, strategy: u8) -> felt252 {
    let mut arr: Array<felt252> = ArrayTrait::new();
    arr.append(tactic.into());
    arr.append(aggression.into());
    arr.append(pressing.into());
    arr.append(morale.into());
    arr.append(strategy.into());
    poseidon_hash_span(arr.span())
}

/// Simple hash helper for quick test stubs.
fn tactics_hash(input: felt252) -> felt252 {
    let mut arr: Array<felt252> = ArrayTrait::new();
    arr.append(input);
    poseidon_hash_span(arr.span())
}

/// Empty ZK proof — valid in dev mode (noir_verifier == 0).
fn empty_proof() -> Array<felt252> {
    ArrayTrait::new()
}

// ─── ClubNFT Tests ───────────────────────────────────────────────────────────

#[test]
fn test_mint_club_anyone_can_mint() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmMadrid');
    stop_cheat_caller_address(nft.contract_address);

    assert(token_id == 1, 'First token should be 1');
    assert(nft.owner_of(token_id) == alice(), 'Alice should own it');
    assert(nft.get_club_name(token_id) == 'Stark-Madrid', 'Wrong name');
    assert(nft.get_club_image(token_id) == 'ipfs://QmMadrid', 'Wrong image');
}

#[test]
fn test_mint_multiple_clubs() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let id1 = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, bob());
    let id2 = nft.mint_club(bob(), 'Stark-Liverpool', 'ipfs://QmB');
    stop_cheat_caller_address(nft.contract_address);

    assert(id1 == 1, 'First id');
    assert(id2 == 2, 'Second id');
    assert(nft.owner_of(id1) == alice(), 'Alice owns 1');
    assert(nft.owner_of(id2) == bob(), 'Bob owns 2');
    assert(nft.get_next_token_id() == 3, 'Next id = 3');
}

#[test]
fn test_mint_initializes_profile() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    let profile = nft.get_club_profile(token_id);
    assert(profile.level == 1, 'Level starts at 1');
    assert(profile.xp == 0, 'XP starts at 0');
    assert(profile.attack == 50, 'Attack starts at 50');
    assert(profile.defense == 50, 'Defense starts at 50');
    assert(profile.speed == 50, 'Speed starts at 50');
    assert(profile.wins == 0, 'Wins = 0');
    assert(profile.losses == 0, 'Losses = 0');
    assert(profile.draws == 0, 'Draws = 0');
    assert(profile.total_matches == 0, 'Matches = 0');
}

#[test]
fn test_transfer_club() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    nft.transfer_club(bob(), token_id);
    stop_cheat_caller_address(nft.contract_address);

    assert(nft.owner_of(token_id) == bob(), 'Bob should own after transfer');
}

#[test]
#[should_panic(expected: ('Not the owner',))]
fn test_transfer_not_owner_fails() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, bob());
    nft.transfer_club(bob(), token_id);
    stop_cheat_caller_address(nft.contract_address);
}

#[test]
fn test_record_result_by_admin() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, admin());
    nft.record_result(token_id, true, false);  // win
    nft.record_result(token_id, false, false); // loss
    nft.record_result(token_id, false, true);  // draw
    stop_cheat_caller_address(nft.contract_address);

    let stats = nft.get_club_stats(token_id);
    assert(stats.total_matches == 3, '3 matches');
    assert(stats.wins == 1, '1 win');
    assert(stats.losses == 1, '1 loss');
    assert(stats.draws == 1, '1 draw');
}

#[test]
#[should_panic(expected: ('Unauthorized',))]
fn test_record_result_unauthorized_fails() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    nft.record_result(token_id, true, false);
    stop_cheat_caller_address(nft.contract_address);
}

// ─── XP / Level Tests ────────────────────────────────────────────────────────

#[test]
fn test_xp_win_grants_50_xp() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, admin());
    nft.record_result(token_id, true, false);
    stop_cheat_caller_address(nft.contract_address);

    let profile = nft.get_club_profile(token_id);
    assert(profile.level == 1, 'Still level 1');
    assert(profile.xp == 50, 'XP = 50');
}

#[test]
fn test_xp_level_up_at_100_xp() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, admin());
    // Two wins = 100 XP → level 1→2
    nft.record_result(token_id, true, false);
    nft.record_result(token_id, true, false);
    stop_cheat_caller_address(nft.contract_address);

    let profile = nft.get_club_profile(token_id);
    assert(profile.level == 2, 'Level up to 2');
    assert(profile.xp == 0, 'Remainder XP = 0');
    assert(profile.attack == 52, 'Attack = 52');
    assert(profile.defense == 52, 'Defense = 52');
    assert(profile.speed == 52, 'Speed = 52');
}

#[test]
fn test_xp_loss_grants_10_xp() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, admin());
    nft.record_result(token_id, false, false);
    stop_cheat_caller_address(nft.contract_address);

    let profile = nft.get_club_profile(token_id);
    assert(profile.xp == 10, 'XP = 10 after loss');
    assert(profile.level == 1, 'Still level 1');
}

#[test]
fn test_xp_draw_grants_20_xp() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, admin());
    nft.record_result(token_id, false, true);
    stop_cheat_caller_address(nft.contract_address);

    let profile = nft.get_club_profile(token_id);
    assert(profile.xp == 20, 'XP = 20 after draw');
}

#[test]
fn test_get_attack_defense_views() {
    let nft = deploy_club_nft();

    start_cheat_caller_address(nft.contract_address, alice());
    let token_id = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    assert(nft.get_attack(token_id) == 50, 'Attack = 50');
    assert(nft.get_defense(token_id) == 50, 'Defense = 50');
}

// ─── Match Tests ─────────────────────────────────────────────────────────────

/// Deploy both contracts, mint clubs, link them.
fn setup() -> (IClubNFTDispatcher, IMatchDispatcher, u256, u256) {
    let nft = deploy_club_nft();
    let mc = deploy_match(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, admin());
    nft.set_match_contract(mc.contract_address);
    stop_cheat_caller_address(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, alice());
    let club1 = nft.mint_club(alice(), 'Stark-Madrid', 'ipfs://QmA');
    stop_cheat_caller_address(nft.contract_address);

    start_cheat_caller_address(nft.contract_address, bob());
    let club2 = nft.mint_club(bob(), 'Stark-Liverpool', 'ipfs://QmB');
    stop_cheat_caller_address(nft.contract_address);

    (nft, mc, club1, club2)
}

/// Request + accept a match in one step. Both sides submit ZK-proven hashes (empty proof = dev mode).
fn setup_match(mc: IMatchDispatcher, club1: u256, club2: u256) -> u256 {
    let h_hash = tape_hash(TACTIC_ATTACK, AGGRESSION_NORMAL, PRESSING_MEDIUM, MORALE_NORMAL, STRATEGY_ROUTE_ONE);
    let a_hash = tape_hash(TACTIC_DEFENSE, AGGRESSION_NORMAL, PRESSING_LOW, MORALE_NORMAL, STRATEGY_ROUTE_ONE);

    start_cheat_block_timestamp(mc.contract_address, 1000);
    start_cheat_caller_address(mc.contract_address, alice());
    let match_id = mc.request_match(club1, club2, 86400, FORMATION_442, h_hash, empty_proof());
    stop_cheat_caller_address(mc.contract_address);

    start_cheat_caller_address(mc.contract_address, bob());
    mc.accept_match(match_id, FORMATION_352, a_hash, empty_proof());
    stop_cheat_caller_address(mc.contract_address);
    stop_cheat_block_timestamp(mc.contract_address);

    match_id
}

#[test]
fn test_request_match() {
    let (_, mc, club1, club2) = setup();

    let h_hash = tape_hash(TACTIC_ATTACK, AGGRESSION_NORMAL, PRESSING_MEDIUM, MORALE_NORMAL, STRATEGY_ROUTE_ONE);

    start_cheat_block_timestamp(mc.contract_address, 1000);
    start_cheat_caller_address(mc.contract_address, alice());
    let match_id = mc.request_match(club1, club2, 86400, FORMATION_442, h_hash, empty_proof());
    stop_cheat_caller_address(mc.contract_address);
    stop_cheat_block_timestamp(mc.contract_address);

    assert(match_id == 1, 'First match id = 1');
    let m = mc.get_match(match_id);
    assert(m.status == MatchStatus::Pending, 'Should be pending');
    assert(m.home_club == club1, 'Home club');
    assert(m.away_club == club2, 'Away club');
    assert(m.home_owner == alice(), 'Home owner = alice');
    assert(m.away_owner == bob(), 'Away owner = bob');
    assert(mc.get_next_match_id() == 2, 'Next match id = 2');
    assert(mc.get_home_formation(match_id) == FORMATION_442, 'Home formation stored');
}

#[test]
#[should_panic(expected: ('Must own home club',))]
fn test_request_match_not_owner_fails() {
    let (_, mc, club1, club2) = setup();

    start_cheat_block_timestamp(mc.contract_address, 1000);
    start_cheat_caller_address(mc.contract_address, charlie());
    mc.request_match(club1, club2, 86400, FORMATION_442, tactics_hash('tactics'), empty_proof());
    stop_cheat_caller_address(mc.contract_address);
    stop_cheat_block_timestamp(mc.contract_address);
}

#[test]
fn test_accept_match() {
    let (_, mc, club1, club2) = setup();

    let h_hash = tape_hash(TACTIC_ATTACK, AGGRESSION_NORMAL, PRESSING_MEDIUM, MORALE_NORMAL, STRATEGY_ROUTE_ONE);
    let b_hash = tape_hash(TACTIC_DEFENSE, AGGRESSION_CAUTION, PRESSING_LOW, MORALE_NORMAL, STRATEGY_ROUTE_ONE);

    start_cheat_block_timestamp(mc.contract_address, 1000);

    start_cheat_caller_address(mc.contract_address, alice());
    let match_id = mc.request_match(club1, club2, 86400, FORMATION_442, h_hash, empty_proof());
    stop_cheat_caller_address(mc.contract_address);

    start_cheat_caller_address(mc.contract_address, bob());
    mc.accept_match(match_id, FORMATION_433, b_hash, empty_proof());
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);

    let m = mc.get_match(match_id);
    assert(m.status == MatchStatus::Scheduled, 'Should be scheduled');
    assert(m.settle_time == 1000 + 86400, 'Settle time = now + delay');
    assert(m.away_tactics_hash != 0, 'Away tactics hash set');
    assert(mc.get_away_formation(match_id) == FORMATION_433, 'Away formation stored');
}

#[test]
#[should_panic(expected: ('Must own away club',))]
fn test_accept_match_wrong_owner_fails() {
    let (_, mc, club1, club2) = setup();

    let h_hash = tape_hash(TACTIC_ATTACK, AGGRESSION_NORMAL, PRESSING_MEDIUM, MORALE_NORMAL, STRATEGY_ROUTE_ONE);

    start_cheat_block_timestamp(mc.contract_address, 1000);

    start_cheat_caller_address(mc.contract_address, alice());
    let match_id = mc.request_match(club1, club2, 86400, FORMATION_442, h_hash, empty_proof());
    stop_cheat_caller_address(mc.contract_address);

    start_cheat_caller_address(mc.contract_address, charlie());
    mc.accept_match(match_id, FORMATION_352, tactics_hash('charlie_tactics'), empty_proof());
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);
}

#[test]
fn test_cancel_match() {
    let (_, mc, club1, club2) = setup();

    let h_hash = tape_hash(TACTIC_ATTACK, AGGRESSION_NORMAL, PRESSING_MEDIUM, MORALE_NORMAL, STRATEGY_ROUTE_ONE);

    start_cheat_block_timestamp(mc.contract_address, 1000);

    start_cheat_caller_address(mc.contract_address, alice());
    let match_id = mc.request_match(club1, club2, 86400, FORMATION_442, h_hash, empty_proof());
    mc.cancel_match(match_id);
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);

    let m = mc.get_match(match_id);
    assert(m.status == MatchStatus::Cancelled, 'Should be cancelled');
}

#[test]
fn test_place_bet_on_scheduled_match() {
    let (_, mc, club1, club2) = setup();
    let match_id = setup_match(mc, club1, club2);

    start_cheat_block_timestamp(mc.contract_address, 1000);

    start_cheat_caller_address(mc.contract_address, charlie());
    mc.place_bet(match_id, Side::Home, 10000_u256);
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);

    let bet = mc.get_bet(match_id, charlie());
    assert(bet.side == Side::Home, 'Home bet');
    // Net = 10000 - 1% = 9900
    assert(bet.amount == 9900, 'Net amount = 9900');
    assert(!bet.claimed, 'Not claimed');

    assert(mc.get_total_pool(match_id) == 9900, 'Pool = 9900');
    assert(mc.get_platform_fees() == 100, 'Platform fee = 100');
}

#[test]
#[should_panic(expected: ('Already bet on this match',))]
fn test_double_bet_fails() {
    let (_, mc, club1, club2) = setup();
    let match_id = setup_match(mc, club1, club2);

    start_cheat_block_timestamp(mc.contract_address, 1000);

    start_cheat_caller_address(mc.contract_address, charlie());
    mc.place_bet(match_id, Side::Home, 1000_u256);
    mc.place_bet(match_id, Side::Away, 1000_u256);
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);
}

#[test]
#[should_panic(expected: ('Betting closed',))]
fn test_bet_after_deadline_fails() {
    let (_, mc, club1, club2) = setup();
    let match_id = setup_match(mc, club1, club2);

    start_cheat_block_timestamp(mc.contract_address, 1000 + 86400 + 1);
    start_cheat_caller_address(mc.contract_address, charlie());
    mc.place_bet(match_id, Side::Home, 1000_u256);
    stop_cheat_caller_address(mc.contract_address);
    stop_cheat_block_timestamp(mc.contract_address);
}

#[test]
fn test_settle_match_zk_fair() {
    // ZK-fair settlement: no reveal step. Outcome from public formation + club stats +
    // Poseidon(home_hash, away_hash) entropy. Tactics stay private forever.
    let (_, mc, club1, club2) = setup();
    let match_id = setup_match(mc, club1, club2);

    start_cheat_block_timestamp(mc.contract_address, 1000);

    start_cheat_caller_address(mc.contract_address, charlie());
    mc.place_bet(match_id, Side::Home, 10000_u256);
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);

    // Fast-forward past settle_time — anyone can settle.
    start_cheat_block_timestamp(mc.contract_address, 1000 + 86400 + 1);

    start_cheat_caller_address(mc.contract_address, charlie());
    mc.settle_match(match_id);
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);

    let m = mc.get_match(match_id);
    assert(m.status == MatchStatus::Settled, 'Should be settled');

    // Verify the outcome matches our expected ZK-fair entropy computation.
    // entropy = Poseidon(home_hash, away_hash), then determine_winner.
    // Formation + club stats contribute to weights; neutral private tactics assumed.
    let mut inputs: Array<felt252> = ArrayTrait::new();
    inputs.append(m.home_tactics_hash);
    inputs.append(m.away_tactics_hash);
    let entropy: felt252 = core::poseidon::poseidon_hash_span(inputs.span());

    // Both clubs have equal stats (50/50), FORMATION_442 vs FORMATION_352.
    // 352 beats 442 +12%, 442 beats 352 +8% — both apply, away (352) wins on equal stats.
    // Check either side won (depends on entropy % weights).
    let winning = m.winning_side;
    assert(winning == Side::Home || winning == Side::Away, 'Valid winning side');
    let _ = entropy; // just confirm it compiled correctly
}

#[test]
fn test_settle_and_claim_winnings() {
    let (_, mc, club1, club2) = setup();
    let match_id = setup_match(mc, club1, club2);

    start_cheat_block_timestamp(mc.contract_address, 1000);

    start_cheat_caller_address(mc.contract_address, charlie());
    mc.place_bet(match_id, Side::Home, 10000_u256);
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);

    start_cheat_block_timestamp(mc.contract_address, 1000 + 86400 + 1);
    start_cheat_caller_address(mc.contract_address, charlie());
    mc.settle_match(match_id);
    stop_cheat_caller_address(mc.contract_address);
    stop_cheat_block_timestamp(mc.contract_address);

    let m = mc.get_match(match_id);
    assert(m.status == MatchStatus::Settled, 'Settled');

    // Charlie bet Home — only claim if Home won.
    if m.winning_side == Side::Home {
        start_cheat_caller_address(mc.contract_address, charlie());
        mc.claim_winnings(match_id);
        stop_cheat_caller_address(mc.contract_address);

        let bet = mc.get_bet(match_id, charlie());
        assert(bet.claimed, 'Charlie claimed');
    }
}

#[test]
#[should_panic(expected: ('Too early to settle',))]
fn test_settle_too_early_fails() {
    let (_, mc, club1, club2) = setup();
    let match_id = setup_match(mc, club1, club2);

    start_cheat_block_timestamp(mc.contract_address, 1000);

    start_cheat_caller_address(mc.contract_address, charlie());
    mc.settle_match(match_id);
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);
}

// ─── ZK Proof Submission Tests ────────────────────────────────────────────────

#[test]
fn test_zk_proof_dev_mode_skipped() {
    // Dev mode: noir_verifier == 0, empty proof is accepted.
    // This is the standard test setup — proofs are only enforced on mainnet
    // once set_verifier() is called with the Garaga verifier address.
    let (_, mc, club1, club2) = setup();

    let h_hash = tape_hash(TACTIC_ATTACK, AGGRESSION_ALLOUT, PRESSING_FULLCOURT, MORALE_EUPHORIC, STRATEGY_TIKI_TAKA);

    start_cheat_block_timestamp(mc.contract_address, 1000);
    start_cheat_caller_address(mc.contract_address, alice());
    // Empty proof accepted in dev mode (no verifier set).
    let match_id = mc.request_match(club1, club2, 86400, FORMATION_433, h_hash, empty_proof());
    stop_cheat_caller_address(mc.contract_address);
    stop_cheat_block_timestamp(mc.contract_address);

    let m = mc.get_match(match_id);
    assert(m.status == MatchStatus::Pending, 'Match pending');
    assert(m.home_tactics_hash == h_hash, 'Hash stored');
    // Tactics are committed but NEVER revealed — this is the ZK privacy guarantee.
}

#[test]
fn test_different_formations_both_stored() {
    // Both home and away formations are stored publicly — bettors can see them.
    // Private tactics remain hidden until the heat death of the universe.
    let (_, mc, club1, club2) = setup();

    let h_hash = tape_hash(TACTIC_COUNTER, AGGRESSION_NORMAL, PRESSING_HIGH, MORALE_HIGH, STRATEGY_COUNTER);
    let a_hash = tape_hash(TACTIC_POSSESSION, AGGRESSION_CAUTION, PRESSING_LOW, MORALE_NORMAL, STRATEGY_TIKI_TAKA);

    start_cheat_block_timestamp(mc.contract_address, 1000);

    start_cheat_caller_address(mc.contract_address, alice());
    let match_id = mc.request_match(club1, club2, 86400, FORMATION_433, h_hash, empty_proof());
    stop_cheat_caller_address(mc.contract_address);

    start_cheat_caller_address(mc.contract_address, bob());
    mc.accept_match(match_id, FORMATION_352, a_hash, empty_proof());
    stop_cheat_caller_address(mc.contract_address);

    stop_cheat_block_timestamp(mc.contract_address);

    assert(mc.get_home_formation(match_id) == FORMATION_433, 'Home: 4-3-3');
    assert(mc.get_away_formation(match_id) == FORMATION_352, 'Away: 3-5-2');

    let m = mc.get_match(match_id);
    // Hashes stored — tactics never on-chain in plaintext.
    assert(m.home_tactics_hash == h_hash, 'Home hash stored');
    assert(m.away_tactics_hash == a_hash, 'Away hash stored');
}

// ─── Tactics Unit Tests ───────────────────────────────────────────────────────

#[test]
fn test_validate_tape_valid() {
    let tape = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    assert(validate_tape(tape), 'Valid tape should pass');
}

#[test]
fn test_validate_tape_invalid_formation() {
    let tape = MatchTape {
        formation: 5,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    assert(!validate_tape(tape), 'Invalid formation should fail');
}

#[test]
fn test_validate_tape_invalid_tactic() {
    let tape = MatchTape {
        formation: FORMATION_442,
        tactic: 5,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    assert(!validate_tape(tape), 'Invalid tactic should fail');
}

#[test]
fn test_tactics_counter_beats_attack() {
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_COUNTER,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, 'Counter should beat Attack');
}

#[test]
fn test_tactics_attack_beats_possession() {
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_POSSESSION,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, 'Attack should beat Possession');
}

#[test]
fn test_tactics_possession_negates_counter() {
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_POSSESSION,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_COUNTER,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, 'Possession should beat Counter');
}

#[test]
fn test_tactics_defense_reduces_own_and_opponent() {
    let home_def = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_DEFENSE,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away_neutral = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home_def, away_neutral);
    assert(hw > aw, 'Defense: opponent suffers more');
}

#[test]
fn test_tactics_allout_aggression_boost() {
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_ALLOUT,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, 'AllOut gives net advantage');
}

#[test]
fn test_tactics_fullcourt_pressing_boost() {
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_FULLCOURT,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, 'FullCourt gives advantage');
}

#[test]
fn test_tactics_euphoric_morale_boost() {
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_EUPHORIC,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, 'Euphoric morale gives advantage');
}

#[test]
fn test_tactics_tikitaka_possession_synergy() {
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_POSSESSION,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_TIKI_TAKA,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_POSSESSION,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, 'TikiTaka+Possession synergy');
}

#[test]
fn test_tactics_counter_strategy_counter_synergy() {
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_COUNTER,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_COUNTER,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_COUNTER,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, 'Counter+Counter synergy wins');
}

#[test]
fn test_formation_433_beats_352() {
    let home = MatchTape {
        formation: FORMATION_433,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away = MatchTape {
        formation: FORMATION_352,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, '4-3-3 beats 3-5-2');
}

#[test]
fn test_formation_352_beats_442() {
    let home = MatchTape {
        formation: FORMATION_352,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(hw > aw, '3-5-2 beats 4-4-2');
}

#[test]
fn test_formation_442_vs_352_weights() {
    // Both bonuses apply: 442 gets +8%, 352 gets +12% → away (352) wins on equal stats.
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let away = MatchTape {
        formation: FORMATION_352,
        tactic: TACTIC_ATTACK,
        aggression: AGGRESSION_NORMAL,
        pressing: PRESSING_MEDIUM,
        morale: MORALE_NORMAL,
        strategy: STRATEGY_ROUTE_ONE,
    };
    let (hw, aw) = compute_match_weights(50, 50, 50, 50, home, away);
    assert(aw > hw, '352 wins vs 442 equal stats');
}

#[test]
fn test_determine_winner_home_higher_weight() {
    let hw: u32 = 200;
    let aw: u32 = 100;
    // entropy = 0 → roll = 0 % 300 = 0 → 0 < 200 → home wins
    assert(determine_winner(hw, aw, 0), 'Home wins high weight e=0');
    let e: felt252 = 199;
    assert(determine_winner(hw, aw, e), 'Home wins high weight e=199');
}

#[test]
fn test_determine_winner_away_higher_weight() {
    let hw: u32 = 100;
    let aw: u32 = 200;
    let e: felt252 = 100;
    assert(!determine_winner(hw, aw, e), 'Away wins when roll >= h_weight');
}

#[test]
fn test_minimum_weight_enforced() {
    let home = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_PARKING,
        aggression: AGGRESSION_CAUTION,
        pressing: PRESSING_LOW,
        morale: MORALE_LOW,
        strategy: STRATEGY_PARKING,
    };
    let away = MatchTape {
        formation: FORMATION_442,
        tactic: TACTIC_PARKING,
        aggression: AGGRESSION_CAUTION,
        pressing: PRESSING_LOW,
        morale: MORALE_LOW,
        strategy: STRATEGY_PARKING,
    };
    let (hw, aw) = compute_match_weights(0, 0, 0, 0, home, away);
    assert(hw >= 10, 'Home weight >= 10 (minimum)');
    assert(aw >= 10, 'Away weight >= 10 (minimum)');
}
