pub const HUMAN_WALK: f32 = 5.8;
pub const HUMAN_SPRINT: f32 = 9.5;
pub const HUMAN_HEIGHT: f32 = 1.8;
pub const HUMAN_RADIUS: f32 = 0.42;
pub const GIANT_WALK: f32 = 7.0;
pub const AI_WALK: f32 = 6.5;
pub const GIANT_BACKWARD_MULT: f32 = 0.74;
/// A growth-mode human backs up slower than it walks forward.
pub const HUMAN_BACKWARD_MULT: f32 = 0.60;
pub const GIANT_RADIUS: f32 = 2.9;
pub const GIANT_START_HEIGHT: f32 = 25.2;
/// Lower-leg contact span at body scale 1 (ankles plus the gap between the
/// feet), used by heavy steps and walk-crush so hits land on the visible
/// shins instead of the broad body capsule. Scaled by the giant's scale.
pub const GIANT_SHIN_RADIUS: f32 = 1.0;
pub const GIANT_DEFAULT_MAX_HEIGHT: f32 = 500.0;
pub const GIANT_GROWTH: f32 = 1.10;
pub const GROWTH_REFERENCE_HEIGHT: f32 = 0.01;
pub const GROWTH_CRUSH_HEIGHT: f32 = 40.0;
pub const GROWTH_TRANSFORM_COINS: f32 = 10.0;
// Divisible by every hit count from one through nine, including mixed-size hits.
pub const GROWTH_BUILDING_INTEGRITY: f32 = 2520.0;
/// Seconds a giant has to walk on after any sit before it may drop into the
/// idle sit again. The old brain rolled `sit_idle_chance` every second with no
/// brake, so a maxed-out giant sat down over and over in the same spot.
pub const SIT_IDLE_COOLDOWN: f32 = 60.0;
pub const BUILDING_LAYER: u32 = 8;
pub const RUBBLE_LAYER: u32 = 16;
/// Fixed harbour footprint: 1,418 m wide (X) × 2,836 m deep (Z) — a 10 × 20 cm
/// rectangle on the palm-top tray. The +Z edge beside Yumeka never moves; any
/// growth goes out through the -Z (north) side only.
pub const MAP_WIDTH: f32 = 1418.0;
pub const MAP_DEPTH: f32 = 2836.0;

/// Apex hold of the heavy step at a body scale, in seconds. Lift (0.42 s) and
/// strike (0.26 s) keep fixed clock speeds at every size; only this hold
/// stretches as giants grow. Mirrors `giant_visual.gd::_swing_hold_seconds`.
pub fn giant_swing_hold_seconds(scale: f32) -> f32 {
    let size = (scale.sqrt() - 1.0).max(0.0) / (30.0_f32.sqrt() - 1.0);
    0.30 + 1.18 * size
}

/// Total airborne duration (lift + apex hold + strike) at a body scale.
pub fn giant_swing_total_seconds(scale: f32) -> f32 {
    0.42 + giant_swing_hold_seconds(scale) + 0.26
}

pub fn giant_size_speed_factor(scale: f32) -> f32 {
    if scale <= 1.0 {
        scale
    } else {
        // Stride stays proportional to the body while lift/strike keep fixed
        // clock speeds and only the apex hold stretches. Matching the gait
        // window to that swing clock needs ground speed to grow exactly with
        // scale * T(1) / T(scale): the per-step advance rate never slows extra
        // with size, and the longer apex pause is the only size slowdown left.
        scale * giant_swing_total_seconds(1.0) / giant_swing_total_seconds(scale)
    }
}

pub fn growth_building_hits(height: f32) -> u32 {
    1 + ((GROWTH_CRUSH_HEIGHT - height - 0.00001).max(0.0) / 5.0).ceil() as u32
}

/// Score-ladder tiers shared by growth mode and brawl: tier heights in meters and
/// the cumulative score needed to jump into each tier. Reaching a threshold jumps
/// straight to the tier height instead of nudging the body by a percentage. Tier 1
/// keeps the human transformation coin budget; tier 4 matches the default cap.
pub const LADDER_HEIGHTS: [f32; 5] = [
    HUMAN_HEIGHT,
    GROWTH_CRUSH_HEIGHT,
    100.0,
    250.0,
    GIANT_DEFAULT_MAX_HEIGHT,
];
/// Each giant tier costs about 35 demolished blocks at the default 1.0 rate
/// (10 → 45 → 80 → 115 points), so a tier arrives in a couple of blocks' worth of
/// walking instead of after half the city has been flattened.
pub const LADDER_SCORES: [f32; 5] = [0.0, GROWTH_TRANSFORM_COINS, 45.0, 80.0, 115.0];
/// Defeating a giant pays the victim's tier award; victims below the first giant
/// tier (fresh brawl spawns, growth-mode humans) still pay the smallest purse.
pub const LADDER_KILL_AWARDS: [f32; 5] = [5.0, 10.0, 25.0, 50.0, 100.0];

/// Tier the given height already sits in (the last tier at or below it).
pub fn ladder_tier_index(height: f32) -> usize {
    let mut tier = 0;
    for (index, step) in LADDER_HEIGHTS.iter().enumerate() {
        if height + 0.001 >= *step {
            tier = index;
        }
    }
    tier
}

/// Next tier above `height` as `(score threshold, tier height)`, or `None` at the
/// top tier or when the configured height cap can never reach the next step.
pub fn next_ladder_tier(height: f32, max_height: f32) -> Option<(f32, f32)> {
    let tier = ladder_tier_index(height);
    LADDER_HEIGHTS.get(tier + 1).and_then(|&step| {
        if step <= max_height + 0.001 {
            Some((LADDER_SCORES[tier + 1], step))
        } else {
            None
        }
    })
}

/// Score awarded to the attacker for defeating a giant of the given height.
pub fn ladder_kill_award(victim_height: f32) -> f32 {
    LADDER_KILL_AWARDS[ladder_tier_index(victim_height)]
}

#[derive(Clone, Copy, Default, PartialEq, Eq)]
pub enum Mode {
    #[default]
    Sandbox,
    Growth,
    Brawl,
}

impl Mode {
    pub const ALL: [Self; 3] = [Self::Sandbox, Self::Growth, Self::Brawl];

    pub fn has_growth(self) -> bool {
        matches!(self, Self::Growth | Self::Brawl)
    }

    /// Every mode rides the same palm-sized diorama tray beside the seated giant, so all
    /// of them share the 10 cm tabletop scale and the ~86° upward body-camera range.
    pub fn uses_palm_tabletop(self) -> bool {
        matches!(self, Self::Sandbox | Self::Growth | Self::Brawl)
    }

    pub fn allows_step_demolition(self, scale: f32) -> bool {
        match self {
            Self::Sandbox | Self::Brawl => true,
            Self::Growth => scale >= GROWTH_CRUSH_HEIGHT / GIANT_START_HEIGHT,
        }
    }

    pub fn key(self) -> &'static str {
        match self {
            Self::Sandbox => "giant",
            Self::Growth => "growth",
            Self::Brawl => "brawl",
        }
    }
}

#[derive(Default)]
pub struct GiantProgress {
    pub destroyed: u32,
    pub collected: u32,
    /// Growth/brawl ladder score. During the human stage it only banks coin
    /// value; giant-stage coins, demolitions and defeats all pay into it.
    pub score: f32,
    pub growth_count: u32,
}

impl GiantProgress {
    pub fn sandbox_heavy_attacks_destroy(&self) -> bool {
        self.destroyed >= 3
    }

    pub fn next_scale(&self, starting_scale: f32, max_scale: f32) -> f32 {
        (starting_scale * GIANT_GROWTH.powf((self.growth_count + 1) as f32)).min(max_scale)
    }


    pub fn record_coin(&mut self, value: f32) {
        self.collected += 1;
        self.score += value;
    }

    pub fn record_score(&mut self, value: f32) {
        self.score += value;
    }

    pub fn ready_to_transform(&self) -> bool {
        self.score >= GROWTH_TRANSFORM_COINS
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Damage {
    Ignored,
    Cracked,
    Destroyed,
}

pub struct Integrity {
    remaining: f32,
    last_strike: Option<u64>,
}

impl Default for Integrity {
    fn default() -> Self {
        Self::with_health(2.0)
    }
}

impl Integrity {
    pub fn with_health(health: f32) -> Self {
        Self {
            remaining: health,
            last_strike: None,
        }
    }

    pub fn blocks(&self) -> bool {
        self.remaining > 0.0
    }

    pub fn hit(&mut self, strike: u64, amount: f32, destroy_on_hit: bool) -> Damage {
        if !self.blocks() || self.last_strike == Some(strike) {
            return Damage::Ignored;
        }
        self.last_strike = Some(strike);
        self.remaining = if destroy_on_hit {
            0.0
        } else {
            self.remaining - amount
        };
        if self.blocks() {
            Damage::Cracked
        } else {
            Damage::Destroyed
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn growth_demolition_counts_hits_in_five_meter_bands() {
        for (height, hits) in [
            (40.0, 1),
            (39.9, 2),
            (35.0, 2),
            (34.9, 3),
            (30.0, 3),
            (5.0, 8),
            (3.0, 9),
        ] {
            assert_eq!(growth_building_hits(height), hits);
            let mut building = Integrity::with_health(GROWTH_BUILDING_INTEGRITY);
            let damage = GROWTH_BUILDING_INTEGRITY / hits as f32;
            for strike in 1..hits {
                assert_eq!(
                    building.hit(u64::from(strike), damage, false),
                    Damage::Cracked
                );
            }
            assert_eq!(
                building.hit(u64::from(hits), damage, false),
                Damage::Destroyed
            );
        }
    }

    #[test]
    fn two_distinct_impacts_remove_blocking() {
        let mut target = Integrity::default();
        assert!(target.blocks());
        assert_eq!(target.hit(10, 1.0, false), Damage::Cracked);
        assert_eq!(target.hit(10, 1.0, false), Damage::Ignored);
        assert!(target.blocks());
        assert_eq!(target.hit(11, 1.0, false), Damage::Destroyed);
        assert!(!target.blocks());
        assert_eq!(target.hit(12, 1.0, true), Damage::Ignored);
    }


    #[test]
    fn giant_size_speed_factor_scales_upward_for_larger_giants() {
        assert!((giant_size_speed_factor(0.5) - 0.5).abs() < 1e-6);
        assert!((giant_size_speed_factor(1.0) - 1.0).abs() < 1e-6);
        assert!(giant_size_speed_factor(1.6) > 1.0);
        assert!(giant_size_speed_factor(3.5) > giant_size_speed_factor(1.6));
        assert!(giant_size_speed_factor(8.0) > giant_size_speed_factor(3.5));
    }

    #[test]
    fn heavy_step_hold_keeps_growing_above_the_default_height_limit() {
        assert_eq!(giant_swing_hold_seconds(0.5), giant_swing_hold_seconds(1.0));
        for (smaller, larger) in [(1.0, 4.0), (4.0, 20.0), (30.0, 80.0)] {
            assert!(giant_swing_hold_seconds(larger) > giant_swing_hold_seconds(smaller));
            let fixed_motion = giant_swing_total_seconds(larger) - giant_swing_hold_seconds(larger);
            assert!((fixed_motion - 0.68).abs() < 1e-6);
        }
    }

    #[test]
    fn giant_growth_compounds_by_ten_percent_up_to_the_configured_height() {
        let max_scale = GIANT_DEFAULT_MAX_HEIGHT / GIANT_START_HEIGHT;
        let mut progress = GiantProgress::default();
        let mut prev = 1.0;
        for count in 0..31 {
            progress.growth_count = count;
            let cur = progress.next_scale(1.0, max_scale);
            assert!(((cur / prev) - GIANT_GROWTH).abs() < 1e-5);
            prev = cur;
        }
        assert!(prev < max_scale);
        progress.growth_count = 31;
        assert_eq!(progress.next_scale(1.0, max_scale), max_scale);
        assert!(progress.next_scale(1.0, 1000.0 / GIANT_START_HEIGHT) > max_scale);
        progress.growth_count = 0;
        assert_eq!(progress.next_scale(2.0, 2.05), 2.05);
        assert!((progress.next_scale(2.0, max_scale) - 2.2).abs() < 1e-6);
    }

    #[test]
    fn ladder_tier_gaps_take_a_couple_of_dozen_blocks() {
        // At the default 1.0 building rate every demolished block pays one point, so a
        // gap of 25-40 points is 25-40 blocks: one tier per block, not one tier per city.
        let gaps: Vec<f32> = LADDER_SCORES.windows(2).map(|pair| pair[1] - pair[0]).collect();
        assert_eq!(gaps.len(), 4);
        assert_eq!(gaps[0], GROWTH_TRANSFORM_COINS);
        for gap in &gaps[1..] {
            assert!(*gap >= 25.0 && *gap <= 40.0, "tier gap {gap} is outside the 25-40 block band");
        }
        // The full ladder therefore costs well under 120 blocks instead of the old 190.
        assert!(LADDER_SCORES[4] <= 120.0);
    }

    #[test]
    fn ladder_tiers_cover_heights_scores_and_awards() {
        for (index, step) in LADDER_HEIGHTS.iter().enumerate() {
            assert_eq!(ladder_tier_index(*step), index);
        }
        assert_eq!(ladder_tier_index(25.2), 0);
        assert_eq!(ladder_tier_index(600.0), 4);
        assert_eq!(ladder_tier_index(0.5), 0);
        // Fresh brawl giants sit between tiers and climb from tier 1's threshold.
        assert_eq!(next_ladder_tier(25.2, GIANT_DEFAULT_MAX_HEIGHT), Some((LADDER_SCORES[1], GROWTH_CRUSH_HEIGHT)));
        assert_eq!(
            next_ladder_tier(GROWTH_CRUSH_HEIGHT, GIANT_DEFAULT_MAX_HEIGHT),
            Some((45.0, 100.0))
        );
        // The top tier and unreachable steps report no next tier.
        assert_eq!(next_ladder_tier(GIANT_DEFAULT_MAX_HEIGHT, GIANT_DEFAULT_MAX_HEIGHT), None);
        assert_eq!(next_ladder_tier(250.0, 300.0), None);
        for (victim, award) in [(1.8, 5.0), (25.2, 5.0), (40.0, 10.0), (100.0, 25.0), (250.0, 50.0), (500.0, 100.0)] {
            assert_eq!(ladder_kill_award(victim), award);
        }
    }
}
