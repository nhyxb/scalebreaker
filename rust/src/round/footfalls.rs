use super::*;

/// Broad-phase reach used for navigation and danger scoring. Actual hit tests
/// use the current shoe's outline and never this radius.
pub(super) fn footfall_reach(scale: f32) -> f32 {
    7.5 * scale
}

/// A roof deeper than this fraction of the body height below the sole plane sits
/// under the shoe instead of in front of it, so the foot passes over it.
const SOLE_LIFT_TOLERANCE: f32 = 0.02;
/// How far above the sole plane the shin still meets a facade, as a fraction of
/// the body height (roughly knee height).
const SHIN_REACH: f32 = 0.30;

/// Vertical half of the walk-crush gate: the building has to meet the leg. A roof
/// may sit a hair under the sole plane before the shoe simply passes over it, and
/// a base may sit no higher than knee height above that plane. Pure maths so the
/// proportions stay unit-testable without the engine.
fn limb_reaches(sole_y: f32, base: f32, top: f32, height: f32) -> bool {
    top + height * SOLE_LIFT_TOLERANCE >= sole_y && base <= sole_y + height * SHIN_REACH
}

#[derive(Clone)]
pub(super) struct Footfall {
    pub center: Vector3,
    pub yaw: f32,
    pub half_extents: Vector2,
    pub left: bool,
    /// The skin's convex sole outline, normalized in local X/Z (toe toward -Z).
    pub profile: PackedVector2Array,
}

impl Footfall {
    pub fn from_script(contact: &VarDictionary) -> Option<Self> {
        let center: Vector3 = contact.get("center")?.try_to().ok()?;
        let yaw: f32 = contact.get("yaw")?.try_to().ok()?;
        let half_extents: Vector2 = contact.get("half_extents")?.try_to().ok()?;
        let left: bool = contact.get("left")?.try_to().ok()?;
        let profile: PackedVector2Array = contact.get("profile")?.try_to().ok()?;
        if !center.is_finite()
            || !yaw.is_finite()
            || !half_extents.is_finite()
            || half_extents.x <= 0.0
            || half_extents.y <= 0.0
            || profile.len() < 3
        {
            return None;
        }
        Some(Self {
            center,
            yaw,
            half_extents,
            left,
            profile,
        })
    }

    pub fn bounds(&self) -> f32 {
        self.half_extents.length()
    }

    fn local(&self, point: Vector3) -> Vector2 {
        let offset = (point - self.center).rotated(Vector3::UP, -self.yaw);
        Vector2::new(offset.x, offset.z)
    }

    pub fn reaches(&self, point: Vector3, radius: f32) -> bool {
        if horizontal(point - self.center).length_squared() > (self.bounds() + radius).powi(2) {
            return false;
        }
        let shape = LocalSole {
            points: self.profile.as_slice(),
            half_extents: self.half_extents,
        };
        shape.reaches(self.local(point), radius)
    }

    pub fn touches(&self, footprint: Footprint) -> bool {
        let half = footprint.size * 0.5;
        let corners = [
            Vector3::new(-half.x, 0.0, -half.z),
            Vector3::new(half.x, 0.0, -half.z),
            Vector3::new(half.x, 0.0, half.z),
            Vector3::new(-half.x, 0.0, half.z),
        ]
        .map(|corner| self.local(footprint.transform * corner));
        let shape = LocalSole {
            points: self.profile.as_slice(),
            half_extents: self.half_extents,
        };
        shape.touches(&corners)
    }

    /// Tight walk-crush test for one shoe: the sole outline (or the ankle shin disc of
    /// radius `shin`) has to overlap the building plan *and* the building has to be tall
    /// enough to meet the leg. `height` is the giant's body height, so both the tolerance
    /// band under the sole plane and the shin reach above it keep their proportions.
    ///
    /// This is the whole gate for walking demolition: a building between the legs, or one
    /// whose roof sits well below a sole planted on a taller tower, never qualifies.
    pub fn crushes(&self, footprint: Footprint, shin: f32, height: f32) -> bool {
        let base = footprint.transform.origin.y;
        let top = base + footprint.size.y.abs();
        limb_reaches(self.center.y, base, top, height)
            && (footprint.touches(self.center, shin) || self.touches(footprint))
    }

    pub fn set_debug(&self, row: &mut VarDictionary, landed: bool) {
        if landed {
            row.set("last_footfall_center", self.center);
            row.set("last_footfall_yaw", self.yaw);
            row.set("last_footfall_half_extents", self.half_extents);
            row.set("last_footfall_left", self.left);
        } else {
            row.set("footfall_center", self.center);
            row.set("footfall_yaw", self.yaw);
            row.set("footfall_half_extents", self.half_extents);
            row.set("footfall_left", self.left);
            row.set("footfall_profile", &self.profile);
        }
    }
}

#[derive(Clone)]
pub(super) struct FootfallPreview {
    pub sole: Footfall,
    pub eta: f32,
    /// Where the swinging shoe is *right now*, at its real height. Walk-crush needs
    /// it because a giant's stride can be longer than a whole lot: the foot breaks
    /// facades it sweeps through long before it reaches its landing point.
    pub swing: Option<Footfall>,
}

impl FootfallPreview {
    pub fn from_script(value: Variant) -> Option<Self> {
        let dict: VarDictionary = value.try_to().ok()?;
        let eta: f32 = dict.get("eta")?.try_to().ok()?;
        let swing = dict
            .get("swing_now")
            .and_then(|value| Footfall::from_script(&value.try_to::<VarDictionary>().ok()?));
        Some(Self {
            sole: Footfall::from_script(&dict)?,
            eta,
            swing,
        })
    }

    pub fn threatens(&self, position: Vector3, radius: f32) -> bool {
        (position.y - self.sole.center.y).abs() <= (radius * 2.0).max(0.25)
            && self.sole.reaches(position, radius)
    }
}

struct LocalSole<'a> {
    points: &'a [Vector2],
    half_extents: Vector2,
}

impl LocalSole<'_> {
    fn edges(&self) -> impl Iterator<Item = (Vector2, Vector2)> + '_ {
        edges(self.points).map(|(a, b)| (a * self.half_extents, b * self.half_extents))
    }

    fn reaches(&self, point: Vector2, radius: f32) -> bool {
        point_in_convex_polygon(self.edges(), point)
            || self.edges().any(|(a, b)| {
                let edge = b - a;
                let t = ((point - a).dot(edge) / edge.length_squared().max(f32::MIN_POSITIVE))
                    .clamp(0.0, 1.0);
                point.distance_squared_to(a + edge * t) <= radius * radius
            })
    }

    fn touches(&self, corners: &[Vector2; 4]) -> bool {
        // Separating axes for both convex polygons include every outline edge.
        let sole = || self.points.iter().map(|point| *point * self.half_extents);
        self.edges().chain(edges(corners)).all(|(a, b)| {
            let axis = Vector2::new(b.y - a.y, a.x - b.x);
            let bounds = |points: &mut dyn Iterator<Item = Vector2>| {
                points.fold((f32::INFINITY, f32::NEG_INFINITY), |(min, max), point| {
                    let projection = point.dot(axis);
                    (min.min(projection), max.max(projection))
                })
            };
            let (sole_min, sole_max) = bounds(&mut sole());
            let (target_min, target_max) = bounds(&mut corners.iter().copied());
            sole_min <= target_max && target_min <= sole_max
        })
    }
}

fn edges(points: &[Vector2]) -> impl Iterator<Item = (Vector2, Vector2)> + '_ {
    points
        .iter()
        .copied()
        .zip(points.iter().copied().cycle().skip(1))
}

fn point_in_convex_polygon(
    edges: impl Iterator<Item = (Vector2, Vector2)>,
    point: Vector2,
) -> bool {
    let mut positive = false;
    let mut negative = false;
    for (start, end) in edges {
        let side = (end - start).cross(point - start);
        positive |= side > 0.0;
        negative |= side < 0.0;
        if positive && negative {
            return false;
        }
    }
    true
}

#[cfg(test)]
mod tests {
    use super::*;

    const OUTLINE: [Vector2; 7] = [
        Vector2::new(-0.60, -1.0),
        Vector2::new(0.65, -1.0),
        Vector2::new(1.0, -0.55),
        Vector2::new(0.45, 0.95),
        Vector2::new(-0.35, 1.0),
        Vector2::new(-0.6, 0.3),
        Vector2::new(-1.0, -0.55),
    ];

    #[test]
    fn sole_hit_uses_shaped_edges_and_world_radius() {
        let sole = LocalSole {
            points: &OUTLINE,
            half_extents: Vector2::new(1.0, 2.0),
        };
        assert!(sole.reaches(Vector2::new(-0.4, -1.9), 0.0));
        assert!(!sole.reaches(Vector2::new(0.85, 1.70), 0.20));
        assert!(sole.reaches(Vector2::new(0.85, 1.70), 0.36));
    }

    #[test]
    fn rotated_building_edges_intersect_the_sole_but_corner_voids_do_not() {
        let sole = LocalSole {
            points: &OUTLINE,
            half_extents: Vector2::new(1.0, 2.0),
        };
        let crossing = [
            Vector2::new(-3.0, -0.4),
            Vector2::new(-2.9, -0.6),
            Vector2::new(3.0, 0.4),
            Vector2::new(2.9, 0.6),
        ];
        let outside = [
            Vector2::new(0.85, 1.9),
            Vector2::new(1.0, 1.8),
            Vector2::new(1.15, 1.9),
            Vector2::new(1.0, 2.0),
        ];
        assert!(sole.touches(&crossing));
        assert!(!sole.touches(&outside));
    }

    #[test]
    fn walk_crush_band_keeps_unreached_buildings_standing() {
        // 25.2 m body: the sole plane may float 0.5 m over a roof, the shin keeps
        // 7.6 m of reach above it.
        assert!(limb_reaches(0.0, 0.0, 1.0, 25.2));
        assert!(limb_reaches(0.0, 7.0, 20.0, 25.2));
        // A shed whose roof sits below the shoe does not collapse under it.
        assert!(!limb_reaches(60.0, 0.0, 5.0, 100.0));
        // An elevated lot above knee height is out of a small giant's reach.
        assert!(!limb_reaches(0.0, 40.0, 80.0, 25.2));
    }
}
