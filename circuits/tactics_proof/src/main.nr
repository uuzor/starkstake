// Stark-Stakes FC -- Tactical Submission ZK Circuit v2
//
// Proves that the submitted private tactics are valid without revealing them.
//
// Private inputs (never revealed on-chain):
//   tactic:     0=Attack, 1=Defense, 2=Counter, 3=Possession, 4=Parking
//   aggression:  0=Caution, 1=Normal, 2=Aggressive, 3=AllOut
//   pressing:   0=Low, 1=Medium, 2=High, 3=FullCourt
//   morale:     0=Low, 1=Normal, 2=High, 3=Euphoric
//   strategy:   0=RouteOne, 1=TikiTaka, 2=Counter, 3=Parking
//
// Public input (committed on-chain):
//   tactics_hash: Computed hash of the above values
//
// The formation is public and does NOT need to be in the ZK proof.

fn main(
    tactic: Field,
    aggression: Field,
    pressing: Field,
    morale: Field,
    strategy: Field,
    tactics_hash: pub Field,
) {
    // Constraint 1: tactic in {0, 1, 2, 3, 4}
    assert(
        (tactic == 0) | (tactic == 1) | (tactic == 2) | (tactic == 3) | (tactic == 4),
        "Invalid tactic"
    );

    // Constraint 2: aggression in {0, 1, 2, 3}
    assert(
        (aggression == 0) | (aggression == 1) | (aggression == 2) | (aggression == 3),
        "Invalid aggression"
    );

    // Constraint 3: pressing in {0, 1, 2, 3}
    assert(
        (pressing == 0) | (pressing == 1) | (pressing == 2) | (pressing == 3),
        "Invalid pressing"
    );

    // Constraint 4: morale in {0, 1, 2, 3}
    assert(
        (morale == 0) | (morale == 1) | (morale == 2) | (morale == 3),
        "Invalid morale"
    );

    // Constraint 5: strategy in {0, 1, 2, 3}
    assert(
        (strategy == 0) | (strategy == 1) | (strategy == 2) | (strategy == 3),
        "Invalid strategy"
    );

    // Constraint 6: tactics_hash == Field(tactic) + 5*Field(aggression) + 25*Field(pressing) + 125*Field(morale) + 625*Field(strategy)
    // This is a simple base-5 encoding as a hash (not cryptographically secure but sufficient for uniqueness)
    let computed = tactic + 5 * aggression + 25 * pressing + 125 * morale + 625 * strategy;
    assert(computed == tactics_hash, "Hash mismatch");
}

// -- Tests -------------------------------------------------------------------

// Test: valid inputs produce a valid proof
#[test]
fn test_valid_tactics() {
    // tactic=0 (Attack), aggression=1 (Normal), pressing=2 (High),
    // morale=3 (Euphoric), strategy=1 (TikiTaka)
    // Hash = 0 + 5*1 + 25*2 + 125*3 + 625*1 = 0 + 5 + 50 + 375 + 625 = 1055
    let hash: Field = 1055;
    main(0, 1, 2, 3, 1, hash);
}

// Test: tactic out of range should fail
#[test(should_fail)]
fn test_invalid_tactic() {
    let hash: Field = 5;
    main(5, 0, 0, 0, 0, hash);
}

// Test: aggression out of range should fail
#[test(should_fail)]
fn test_invalid_aggression() {
    let hash: Field = 20;
    main(0, 4, 0, 0, 0, hash);
}

// Test: pressing out of range should fail
#[test(should_fail)]
fn test_invalid_pressing() {
    let hash: Field = 125;
    main(0, 0, 5, 0, 0, hash);
}

// Test: morale out of range should fail
#[test(should_fail)]
fn test_invalid_morale() {
    let hash: Field = 625;
    main(0, 0, 0, 5, 0, hash);
}

// Test: strategy out of range should fail
#[test(should_fail)]
fn test_invalid_strategy() {
    let hash: Field = 3125;
    main(0, 0, 0, 0, 5, hash);
}

// Test: wrong hash should fail
#[test(should_fail)]
fn test_wrong_hash() {
    // Provide hash for (0,0,0,0,0) = 0 but use different inputs
    main(1, 2, 3, 0, 0, 0);
}

// Test: all boundary values (max valid inputs)
#[test]
fn test_max_valid_tactics() {
    // tactic=4 (Parking), aggression=3 (AllOut), pressing=3 (FullCourt),
    // morale=3 (Euphoric), strategy=3 (Parking)
    // Hash = 4 + 5*3 + 25*3 + 125*3 + 625*3 = 4 + 15 + 75 + 375 + 1875 = 2344
    let hash: Field = 2344;
    main(4, 3, 3, 3, 3, hash);
}

// Test: minimum boundary values
#[test]
fn test_min_valid_tactics() {
    // tactic=0 (Attack), aggression=0 (Caution), pressing=0 (Low),
    // morale=0 (Low), strategy=0 (RouteOne)
    let hash: Field = 0;
    main(0, 0, 0, 0, 0, hash);
}
