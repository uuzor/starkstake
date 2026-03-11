/// Stark-Stakes FC — Expanded Tactical Engine v2
///
/// Formation (PUBLIC, 3 options):
///   0 = 4-4-2 Classic
///   1 = 4-3-3 Wide
///   2 = 3-5-2 Midfield
///
/// Tactic (PRIVATE, 5 options):
///   0 = Attack
///   1 = Defense
///   2 = Counter
///   3 = Possession
///   4 = Parking
///
/// Aggression (PRIVATE, 4 options):
///   0 = Caution
///   1 = Normal
///   2 = Aggressive
///   3 = AllOut
///
/// Pressing (PRIVATE, 4 options):
///   0 = Low
///   1 = Medium
///   2 = High
///   3 = FullCourt
///
/// Morale (PRIVATE, 4 options):
///   0 = Low
///   1 = Normal
///   2 = High
///   3 = Euphoric
///
/// Strategy (PRIVATE, 4 options):
///   0 = RouteOne
///   1 = TikiTaka
///   2 = Counter
///   3 = Parking
///
/// Match Resolution:
///   win_probability_home = home_weight / (home_weight + away_weight)
///   Dice roll = Poseidon entropy % (h_weight + a_weight)
///   If roll < h_weight → Home wins
///
/// XP System (constants for documentation):
///   Win  = 50 XP
///   Draw = 20 XP
///   Loss = 10 XP
///   Level threshold: level * 100 XP  (level 1→2 needs 100, level 2→3 needs 200, etc.)
///   Stat gain per level: +2 to each stat, capped at 100

// ── Formation constants (public) ─────────────────────────────────────────────
/// 4-4-2 Classic formation
pub const FORMATION_442: u8 = 0;
/// 4-3-3 Wide formation
pub const FORMATION_433: u8 = 1;
/// 3-5-2 Midfield formation
pub const FORMATION_352: u8 = 2;

// ── Tactic constants (private) ────────────────────────────────────────────────
pub const TACTIC_ATTACK: u8 = 0;
pub const TACTIC_DEFENSE: u8 = 1;
pub const TACTIC_COUNTER: u8 = 2;
pub const TACTIC_POSSESSION: u8 = 3;
pub const TACTIC_PARKING: u8 = 4;

// ── Aggression constants (private) ───────────────────────────────────────────
pub const AGGRESSION_CAUTION: u8 = 0;
pub const AGGRESSION_NORMAL: u8 = 1;
pub const AGGRESSION_AGGRESSIVE: u8 = 2;
pub const AGGRESSION_ALLOUT: u8 = 3;

// ── Pressing constants (private) ─────────────────────────────────────────────
pub const PRESSING_LOW: u8 = 0;
pub const PRESSING_MEDIUM: u8 = 1;
pub const PRESSING_HIGH: u8 = 2;
pub const PRESSING_FULLCOURT: u8 = 3;

// ── Morale constants (private) ───────────────────────────────────────────────
pub const MORALE_LOW: u8 = 0;
pub const MORALE_NORMAL: u8 = 1;
pub const MORALE_HIGH: u8 = 2;
pub const MORALE_EUPHORIC: u8 = 3;

// ── Strategy constants (private) ─────────────────────────────────────────────
pub const STRATEGY_ROUTE_ONE: u8 = 0;
pub const STRATEGY_TIKI_TAKA: u8 = 1;
pub const STRATEGY_COUNTER: u8 = 2;
pub const STRATEGY_PARKING: u8 = 3;

// ── XP constants ─────────────────────────────────────────────────────────────
pub const XP_WIN: u32 = 50;
pub const XP_DRAW: u32 = 20;
pub const XP_LOSS: u32 = 10;

/// MatchTape holds the full tactical submission for one side.
/// formation is public (stored visibly); all other fields are private
/// (committed as a hash until reveal).
#[derive(Drop, Serde, Copy, starknet::Store)]
pub struct MatchTape {
    /// Public formation choice: 0=4-4-2, 1=4-3-3, 2=3-5-2
    pub formation: u8,
    /// Private: 0=Attack, 1=Defense, 2=Counter, 3=Possession, 4=Parking
    pub tactic: u8,
    /// Private: 0=Caution, 1=Normal, 2=Aggressive, 3=AllOut
    pub aggression: u8,
    /// Private: 0=Low, 1=Medium, 2=High, 3=FullCourt
    pub pressing: u8,
    /// Private: 0=Low, 1=Normal, 2=High, 3=Euphoric
    pub morale: u8,
    /// Private: 0=RouteOne, 1=TikiTaka, 2=Counter, 3=Parking
    pub strategy: u8,
}

/// Validate a MatchTape — all fields must be within valid ranges.
/// Returns true if the tape is valid.
pub fn validate_tape(tape: MatchTape) -> bool {
    let valid_formation = tape.formation <= 2;
    let valid_tactic = tape.tactic <= 4;
    let valid_aggression = tape.aggression <= 3;
    let valid_pressing = tape.pressing <= 3;
    let valid_morale = tape.morale <= 3;
    let valid_strategy = tape.strategy <= 3;
    valid_formation && valid_tactic && valid_aggression && valid_pressing && valid_morale && valid_strategy
}

/// Compute effective attack weights for both sides.
///
/// Parameters:
///   home_atk:  home club attack stat (0-100)
///   home_def:  home club defense stat (0-100)
///   away_atk:  away club attack stat (0-100)
///   away_def:  away club defense stat (0-100)
///   home:      home MatchTape (full, post-reveal)
///   away:      away MatchTape (full, post-reveal)
///
/// Returns (home_weight, away_weight) as u32.
/// Minimum weight is always 10.
///
/// Base weight formula: 100 + club_attack
///
/// Interaction matrix:
///   Tactic vs Tactic:
///     Counter vs Attack:       Counter +35%
///     Attack vs Possession:    Attack +20%  (high press disrupts)
///     Possession vs Counter:   Possession -20% on opponent (negates counter)
///     Defense:                 own attack -10%, opponent attack -15%
///     Parking:                 own attack -40%, opponent attack -30%
///
///   Aggression AllOut:         own +40%, opponent +18%
///   Pressing FullCourt:        own +22%, opponent -12%
///   Morale Euphoric:           own +22%
///
///   Strategy synergies:
///     TikiTaka + Possession:   +15%
///     Counter  + Counter:      +20%
///     Parking  + Parking/Defense side: own -20%, opponent -28%
///
///   Formation matchups (applied to the side whose formation beats the other):
///     433 beats 352:  +12%
///     352 beats 442:  +12%
///     442 beats 352:  +8%  (NOTE: spec says 352 beats 442 +12% and 442 beats 352 +8% — intentional asymmetry)
pub fn compute_match_weights(
    home_atk: u8,
    home_def: u8,
    away_atk: u8,
    away_def: u8,
    home: MatchTape,
    away: MatchTape,
) -> (u32, u32) {
    // Use fixed-point arithmetic: work in units of 1/100 to avoid floats.
    // Each weight starts at (100 + club_attack) * 100 in "centi-units".
    // All percentage bonuses are applied multiplicatively as integer math.
    // Final result is divided by 100 back to u32.
    //
    // To keep this safe and simple we work in plain u32 with integer percentages.
    // We represent weights * 100 internally, apply each bonus/penalty as
    //   weight = weight * (100 +/- bonus_pct) / 100
    // then return weight / 100 at the end.

    let h_base: u32 = 100_u32 + home_atk.into();
    let a_base: u32 = 100_u32 + away_atk.into();

    // Scale up to avoid rounding losses: work in centi-units (* 100)
    let mut hw: u32 = h_base * 100;
    let mut aw: u32 = a_base * 100;

    // ── Tactic interactions ───────────────────────────────────────────────────

    // Counter vs Attack: counter gets +35%
    if home.tactic == TACTIC_COUNTER && away.tactic == TACTIC_ATTACK {
        hw = hw * 135 / 100;
    } else if away.tactic == TACTIC_COUNTER && home.tactic == TACTIC_ATTACK {
        aw = aw * 135 / 100;
    }

    // Attack vs Possession: attack gets +20% (high press disrupts possession)
    if home.tactic == TACTIC_ATTACK && away.tactic == TACTIC_POSSESSION {
        hw = hw * 120 / 100;
    } else if away.tactic == TACTIC_ATTACK && home.tactic == TACTIC_POSSESSION {
        aw = aw * 120 / 100;
    }

    // Possession vs Counter: possession negates counter (-20% to counter side)
    if home.tactic == TACTIC_POSSESSION && away.tactic == TACTIC_COUNTER {
        aw = aw * 80 / 100;
    } else if away.tactic == TACTIC_POSSESSION && home.tactic == TACTIC_COUNTER {
        hw = hw * 80 / 100;
    }

    // Defense: own attack -10%, reduces opponent -15%
    if home.tactic == TACTIC_DEFENSE {
        hw = hw * 90 / 100;
        aw = aw * 85 / 100;
    }
    if away.tactic == TACTIC_DEFENSE {
        aw = aw * 90 / 100;
        hw = hw * 85 / 100;
    }

    // Parking: own attack -40%, opponent attack -30%
    if home.tactic == TACTIC_PARKING {
        hw = hw * 60 / 100;
        aw = aw * 70 / 100;
    }
    if away.tactic == TACTIC_PARKING {
        aw = aw * 60 / 100;
        hw = hw * 70 / 100;
    }

    // ── Aggression ────────────────────────────────────────────────────────────

    // AllOut: own +40%, opponent +18% (risky open game)
    if home.aggression == AGGRESSION_ALLOUT {
        hw = hw * 140 / 100;
        aw = aw * 118 / 100;
    }
    if away.aggression == AGGRESSION_ALLOUT {
        aw = aw * 140 / 100;
        hw = hw * 118 / 100;
    }

    // ── Pressing ──────────────────────────────────────────────────────────────

    // FullCourt pressing: own +22%, opponent -12%
    if home.pressing == PRESSING_FULLCOURT {
        hw = hw * 122 / 100;
        aw = if aw * 88 / 100 > 0 { aw * 88 / 100 } else { 0 };
    }
    if away.pressing == PRESSING_FULLCOURT {
        aw = aw * 122 / 100;
        hw = if hw * 88 / 100 > 0 { hw * 88 / 100 } else { 0 };
    }

    // ── Morale ────────────────────────────────────────────────────────────────

    // Euphoric morale: own +22%
    if home.morale == MORALE_EUPHORIC {
        hw = hw * 122 / 100;
    }
    if away.morale == MORALE_EUPHORIC {
        aw = aw * 122 / 100;
    }

    // ── Strategy synergies ────────────────────────────────────────────────────

    // TikiTaka + Possession tactic: +15%
    if home.strategy == STRATEGY_TIKI_TAKA && home.tactic == TACTIC_POSSESSION {
        hw = hw * 115 / 100;
    }
    if away.strategy == STRATEGY_TIKI_TAKA && away.tactic == TACTIC_POSSESSION {
        aw = aw * 115 / 100;
    }

    // Counter strategy + Counter tactic: +20%
    if home.strategy == STRATEGY_COUNTER && home.tactic == TACTIC_COUNTER {
        hw = hw * 120 / 100;
    }
    if away.strategy == STRATEGY_COUNTER && away.tactic == TACTIC_COUNTER {
        aw = aw * 120 / 100;
    }

    // Parking strategy + (Parking or Defense tactic): own -20%, opponent -28%
    if home.strategy == STRATEGY_PARKING {
        if home.tactic == TACTIC_PARKING || home.tactic == TACTIC_DEFENSE {
            hw = hw * 80 / 100;
            aw = aw * 72 / 100;
        }
    }
    if away.strategy == STRATEGY_PARKING {
        if away.tactic == TACTIC_PARKING || away.tactic == TACTIC_DEFENSE {
            aw = aw * 80 / 100;
            hw = hw * 72 / 100;
        }
    }

    // ── Formation matchups ────────────────────────────────────────────────────
    // 433 beats 352: +12%
    // 352 beats 442: +12%
    // 442 beats 352: +8%
    // Mirror bonuses apply to respective sides

    // Home formation vs away formation
    if home.formation == FORMATION_433 && away.formation == FORMATION_352 {
        hw = hw * 112 / 100;
    } else if home.formation == FORMATION_352 && away.formation == FORMATION_442 {
        hw = hw * 112 / 100;
    } else if home.formation == FORMATION_442 && away.formation == FORMATION_352 {
        hw = hw * 108 / 100;
    }

    // Away formation vs home formation (mirror)
    if away.formation == FORMATION_433 && home.formation == FORMATION_352 {
        aw = aw * 112 / 100;
    } else if away.formation == FORMATION_352 && home.formation == FORMATION_442 {
        aw = aw * 112 / 100;
    } else if away.formation == FORMATION_442 && home.formation == FORMATION_352 {
        aw = aw * 108 / 100;
    }

    // Scale back down from centi-units, convert home_def / away_def into
    // a minor defensive reduction on the opposing side (optional stat usage).
    // We apply defense as a small reduction to the opposing weight:
    //   opponent weight *= (100 - def_bonus) / 100
    // where def_bonus = home_def / 10 (range 0-10 from 0-100 stat).
    let h_def_bonus: u32 = home_def.into() / 10;
    let a_def_bonus: u32 = away_def.into() / 10;

    // Apply defense stats: each 10 points of defense reduces opponent by 1%
    aw = aw * (100 - h_def_bonus) / 100;
    hw = hw * (100 - a_def_bonus) / 100;

    // Convert back from centi-units
    let mut h_final: u32 = hw / 100;
    let mut a_final: u32 = aw / 100;

    // Enforce minimum weight of 10
    if h_final < 10 {
        h_final = 10;
    }
    if a_final < 10 {
        a_final = 10;
    }

    (h_final, a_final)
}

/// Determine the winner from computed weights and Poseidon entropy.
///
/// Formula:
///   total = h_weight + a_weight
///   roll  = entropy % total  (as u256 modulo)
///   Home wins if roll < h_weight
///
/// Returns true if home wins, false if away wins.
pub fn determine_winner(h_weight: u32, a_weight: u32, entropy: felt252) -> bool {
    let total: u32 = h_weight + a_weight;
    // Convert entropy to u256 for safe modulo
    let e: u256 = entropy.into();
    let total_u256: u256 = total.into();
    let roll: u256 = e % total_u256;
    let h_u256: u256 = h_weight.into();
    roll < h_u256
}
