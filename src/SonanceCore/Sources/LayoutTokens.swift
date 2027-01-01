// Layout tokens (docs/DESIGN.md "Layout", "Tab bar and mini-vinyl"), in points. Pure values.

public enum Spacing {
    public static let xs: Double = 4
    public static let s: Double = 8
    public static let m: Double = 12
    public static let l: Double = 16
    public static let xl: Double = 20
    public static let xxl: Double = 24
}

/// Corner radii; a capsule is half its height.
public enum Radius {
    public static let control: Double = 14
    /// A small card, one of a row of three.
    public static let tile: Double = 18
    public static let card: Double = 22
}

/// The floating capsule with the four tabs and, at its right end, the well of the record.
public enum TabBarMetrics {
    public static let capsuleHeight: Double = 70
    /// Left of the capsule and right of the well.
    public static let sideMargin: Double = 16
    /// Between the capsule and the well.
    public static let gap: Double = 10
    public static let wellDiameter: Double = 70
    public static let discDiameter: Double = 54
    public static let arcRadius: Double = 32
    /// How far the bar's bottom edge goes inside the bottom safe area, and the least it stays from the screen's edge.
    public static let bottomLift: Double = 8
    public static let minimumBottom: Double = 12
    /// A page ends this far above the bar's top edge, and the fade behind the bar spans it: a row at rest is never
    /// dimmed, a row scrolling under dissolves before it reaches the capsule.
    public static let contentGap: Double = 24
    /// How much of the background the fade has at the bar's top edge, and how far below that edge it is opaque: nothing
    /// shows in the gap between the capsule and the well.
    public static let fadeAtBarTop: Double = 0.9
    public static let fadeOpaqueAfter: Double = 8
    public static let underlineLength: Double = 18
}

/// What every page shares.
public enum PageMetrics {
    /// Left and right of every page: where the system's large titles, the lists and the tab bar's capsule stand.
    public static let margin: Double = 16
    /// The strip of the A-Z index, right of the track rows.
    public static let indexWidth: Double = 22
}
