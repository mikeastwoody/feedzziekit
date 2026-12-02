import SwiftUI
#if os(iOS)
import UIKit
#endif

// The board's chrome as Apple's Journal draws it (FeedzzieKit 0.2.2): the
// title in the bar, with the number of ideas under it (inline since 0.2.4, the
// system's large title before); the status tabs on glass, fixed under the bar;
// and a round "+" floating over the rows at the bottom trailing corner. Each
// iOS 26 API lives here with its fallback for iOS 16–25, chosen by
// ``FZAdaptive``; the board never writes `#available` itself.

// MARK: - Title

extension View {
    /// `title` inline in the bar, beside its buttons, and `subtitle` under
    /// it, as Journal's bar shows them: a bar that keeps its height while the
    /// content scrolls, so the band fixed under it never moves and no title
    /// passes over the bar's buttons. The system's large title (0.2.2–0.2.3)
    /// stopped halfway into the bar after a short drag on iOS 26 and later,
    /// drawn over the back button, and the band under the bar moved with it.
    ///
    /// The subtitle is the bar's own (`navigationSubtitle`) from iOS 26, and
    /// on macOS; before iOS 26 the bar has none, and there is no subtitle (the
    /// board's "All" tab carries the same number). `nil` shows none.
    func feedzzieBarTitle(
        _ title: String,
        subtitle: String?,
        isModernOS: Bool = FZAdaptive.isModernOS
    ) -> some View {
        modifier(FZBarTitle(title: title, subtitle: subtitle, isModernOS: isModernOS))
    }
}

@available(iOS 16, macOS 13, *)
private struct FZBarTitle: ViewModifier {
    let title: String
    let subtitle: String?
    let isModernOS: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        subtitled(
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        )
        #else
        subtitled(content.navigationTitle(title))
        #endif
    }

    @ViewBuilder
    private func subtitled(_ content: some View) -> some View {
        #if os(macOS)
        if let subtitle {
            content.navigationSubtitle(subtitle)
        } else {
            content
        }
        #elseif compiler(>=6.2)
        if isModernOS, #available(iOS 26, *) {
            if let subtitle {
                content.navigationSubtitle(subtitle)
            } else {
                content
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

// MARK: - Groups of the bar's buttons

extension View {
    /// The bar's trailing buttons at `placement`: `separate`, then `grouped`.
    /// From iOS 26 the bar puts buttons side by side on one glass capsule, so
    /// a fixed `ToolbarSpacer` between the two gives `separate` a glass of
    /// its own (the board's bell, beside the capsule of the order and "My
    /// ideas"); before iOS 26 the bar draws no capsule, and they follow one
    /// another. With `separates` false (nothing in `separate`) there is no
    /// spacer.
    func feedzzieBarItems<Separate: ToolbarContent, Grouped: ToolbarContent>(
        separates: Bool,
        placement: ToolbarItemPlacement,
        isModernOS: Bool = FZAdaptive.isModernOS,
        @ToolbarContentBuilder separate: () -> Separate,
        @ToolbarContentBuilder grouped: () -> Grouped
    ) -> some View {
        modifier(FZBarItems(
            separates: separates,
            placement: placement,
            isModernOS: isModernOS,
            separate: separate(),
            grouped: grouped()
        ))
    }
}

@available(iOS 16, macOS 13, *)
private struct FZBarItems<Separate: ToolbarContent, Grouped: ToolbarContent>: ViewModifier {
    let separates: Bool
    let placement: ToolbarItemPlacement
    let isModernOS: Bool
    let separate: Separate
    let grouped: Grouped

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if isModernOS, #available(iOS 26, macOS 26, *) {
            content.toolbar {
                separate
                if separates {
                    ToolbarSpacer(.fixed, placement: placement)
                }
                grouped
            }
        } else {
            content.toolbar {
                separate
                grouped
            }
        }
        #else
        content.toolbar {
            separate
            grouped
        }
        #endif
    }
}

// MARK: - Fixed top band

extension View {
    /// `bar` fixed under the navigation bar while the content scrolls under
    /// it, as a band the content starts below: from iOS 26 the system's
    /// `safeAreaBar`, whose scroll edge effect fades the rows under it (as the
    /// Hazlo app's Analytics pills), with no background of its own, so it
    /// holds only controls with their own surface
    /// (``View/feedzziePillGlass(isSelected:tint:isModernOS:)``); before, a
    /// top safe-area inset on the bar's material, so the rows never show
    /// through it.
    func feedzziePinnedTopBar<Bar: View>(
        isModernOS: Bool = FZAdaptive.isModernOS,
        @ViewBuilder bar: () -> Bar
    ) -> some View {
        modifier(FZPinnedTopBar(isModernOS: isModernOS, bar: bar()))
    }
}

@available(iOS 16, macOS 13, *)
private struct FZPinnedTopBar<Bar: View>: ViewModifier {
    let isModernOS: Bool
    let bar: Bar

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if isModernOS, #available(iOS 26, macOS 26, *) {
            content.safeAreaBar(edge: .top, spacing: 0) { bar }
        } else {
            content.safeAreaInset(edge: .top, spacing: 0) { bar.background(.bar) }
        }
        #else
        content.safeAreaInset(edge: .top, spacing: 0) { bar.background(.bar) }
        #endif
    }
}

// MARK: - Glass of the pills

extension View {
    /// The surface of a control in the board's fixed band of tabs (a status
    /// tab, the notice of a failed load), over the rows that pass under it:
    /// the system's Liquid Glass from iOS 26, tinted with the accent when
    /// `isSelected`; before, a material capsule with a hairline edge, tinted
    /// and edged in the accent when selected.
    ///
    /// The glass is UIKit's (``FZLiquidGlassCapsule``, a `UIGlassEffect`), not
    /// SwiftUI's `glassEffect`: in the Hazlo app, SwiftUI's glass on a row of
    /// pills drew broken and closed the app on coming back to the screen after
    /// a sheet (iOS 27); UIKit's draws the same capsule without that path.
    ///
    /// `cornerRadius`: a rounded rectangle of that radius instead of a capsule,
    /// for a surface that grows to several lines (the notice at the
    /// accessibility text sizes), where a capsule would read as an oval.
    @ViewBuilder
    func feedzziePillGlass(
        isSelected: Bool,
        tint: Color,
        cornerRadius: CGFloat? = nil,
        isModernOS: Bool = FZAdaptive.isModernOS
    ) -> some View {
        #if os(iOS) && compiler(>=6.2)
        if isModernOS, #available(iOS 26, *) {
            background {
                FZLiquidGlassCapsule(tint: isSelected ? tint.opacity(0.22) : nil, cornerRadius: cornerRadius)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        } else {
            materialSurface(isSelected: isSelected, tint: tint, cornerRadius: cornerRadius)
        }
        #else
        materialSurface(isSelected: isSelected, tint: tint, cornerRadius: cornerRadius)
        #endif
    }

    @ViewBuilder
    private func materialSurface(isSelected: Bool, tint: Color, cornerRadius: CGFloat?) -> some View {
        if let cornerRadius {
            materialPill(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), isSelected: isSelected, tint: tint)
        } else {
            materialPill(Capsule(), isSelected: isSelected, tint: tint)
        }
    }

    private func materialPill<S: InsettableShape>(_ shape: S, isSelected: Bool, tint: Color) -> some View {
        background {
            shape
                .fill(isSelected ? tint.opacity(0.22) : .clear)
                .background(.regularMaterial, in: shape)
                .overlay {
                    shape.strokeBorder(
                        isSelected ? tint.opacity(0.62) : Color.primary.opacity(0.18),
                        lineWidth: isSelected ? 1.25 : 0.75
                    )
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

#if os(iOS) && compiler(>=6.2)
/// UIKit's regular Liquid Glass (`UIGlassEffect`) in a capsule, tinted when
/// `tint` is set: the surface ``View/feedzziePillGlass(isSelected:tint:isModernOS:)``
/// puts behind a pill from iOS 26.
///
/// The tint is resolved in the SwiftUI environment it is drawn in, so a switch
/// of light and dark or of Increase Contrast repaints it, and a new effect is
/// set only when that resolved colour changes (setting one restarts the
/// glass), inside the update's transaction so a selection animates with it.
@available(iOS 26, *)
struct FZLiquidGlassCapsule: UIViewRepresentable {
    let tint: Color?
    /// A rounded rectangle of this radius instead of a capsule.
    var cornerRadius: CGFloat? = nil

    func makeUIView(context: Context) -> UIVisualEffectView {
        let resolved = tint?.resolve(in: context.environment)
        let view = UIVisualEffectView(effect: Self.effect(tint: resolved))
        view.cornerConfiguration = cornerRadius.map { .corners(radius: .fixed(Double($0))) } ?? .capsule()
        view.isUserInteractionEnabled = false
        context.coordinator.tint = resolved
        return view
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        let resolved = tint?.resolve(in: context.environment)
        guard context.coordinator.tint != resolved else { return }
        context.coordinator.tint = resolved
        context.animate {
            view.effect = Self.effect(tint: resolved)
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    /// The glass for a tint already resolved in its environment; `nil` is the
    /// untinted glass.
    static func effect(tint: Color.Resolved?) -> UIGlassEffect {
        let effect = UIGlassEffect(style: .regular)
        effect.tintColor = tint.map { UIColor(Color($0)) }
        return effect
    }

    final class Coordinator {
        var tint: Color.Resolved?
    }
}
#endif

// MARK: - The "+"

/// The board's "Suggest an idea": a round "+" floating over the rows at the
/// bottom trailing corner, as in Journal; the list ends with room for it, so
/// it covers no text once the list is at its end. From iOS 26 the system's
/// prominent glass button; before, its prominent bordered button. Either way
/// the "+" is white on the accent lowered until white reads on it
/// (``FZFilledInk``).
///
/// Its name is for VoiceOver ("Suggest an idea"), and a touch and hold shows it
/// in the Large Content Viewer: the button follows the text up to xxxLarge and
/// no further, as the system's bar buttons do, and never draws smaller than
/// 44 pt.
@available(iOS 16, macOS 13, *)
struct FZNewIdeaButton: View {
    let title: String
    /// The board's accent, lowered under white.
    let tint: Color
    /// See ``FZAdaptive``: tests pin it to walk the pre-iOS 26 branch.
    var isModernOS: Bool = FZAdaptive.isModernOS
    let action: () -> Void

    /// The largest text size the button follows.
    static let largestTextSize = DynamicTypeSize.xxxLarge

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.title2.weight(.semibold))
                .foregroundStyle(FZFilledInk.ink)
                .frame(minWidth: 30, minHeight: 30)
        }
        .modifier(FZProminentCircle(isModernOS: isModernOS))
        .tint(FZFilledInk.fill(tint, scheme: colorScheme, contrast: colorSchemeContrast))
        .frame(minWidth: 44, minHeight: 44)
        .dynamicTypeSize(...Self.largestTextSize)
        .accessibilityLabel(title)
        .accessibilityShowsLargeContentViewer {
            Label(title, systemImage: "plus")
        }
        .accessibilityIdentifier("feedzzie.list.newIdea")
    }
}

/// The system's prominent round button: glass from iOS 26, bordered before
/// (a capsule on iOS 16, which has no circle).
@available(iOS 16, macOS 13, *)
private struct FZProminentCircle: ViewModifier {
    let isModernOS: Bool

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if isModernOS, #available(iOS 26, macOS 26, *) {
            content
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .controlSize(.large)
        } else {
            bordered(content)
        }
        #else
        bordered(content)
        #endif
    }

    @ViewBuilder
    private func bordered(_ content: Content) -> some View {
        if #available(iOS 17, macOS 14, *) {
            content
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .controlSize(.large)
        } else {
            content
                .buttonStyle(.borderedProminent)
                #if os(iOS)
                .buttonBorderShape(.capsule)
                #endif
                .controlSize(.large)
        }
    }
}

// MARK: - A failed load

/// What the board's fixed band says under its tabs when a load failed with
/// ideas on screen, which stay: a short line and "Try again", on the band's
/// glass. Never an alert: nothing is blocked. With the board's saved copy on
/// screen, the line says so, with the copy's date (``FZSavedCopyNotice``).
///
/// A capsule, its words and "Try again" on one row; at the accessibility text
/// sizes a rounded rectangle (``cornerRadius``), where several lines would make
/// a capsule an oval, with "Try again" under the words when the row cannot
/// hold both on one line.
@available(iOS 16, macOS 13, *)
struct FZLoadFailureNotice: View {
    var message = FZStrings.string("feedzzie.list.loadError.notice")
    var identifier = "feedzzie.list.loadNotice"
    let retry: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The corners of the notice at the accessibility text sizes.
    static let cornerRadius: CGFloat = 16

    /// Whether the notice is the rounded rectangle of the accessibility text
    /// sizes rather than the capsule.
    static func isRoundedRectangle(at size: DynamicTypeSize) -> Bool {
        size.isAccessibilitySize
    }

    var body: some View {
        Group {
            if Self.isRoundedRectangle(at: dynamicTypeSize) {
                // The row while it holds the words on one line; under them
                // otherwise.
                ViewThatFits(in: .horizontal) {
                    oneRow
                    VStack(alignment: .leading, spacing: 4) {
                        words(alignment: .firstTextBaseline)
                        retryButton
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .feedzziePillGlass(isSelected: false, tint: .clear, cornerRadius: Self.cornerRadius)
            } else {
                oneRow
                    .padding(.horizontal, 14)
                    .feedzziePillGlass(isSelected: false, tint: .clear)
            }
        }
        .font(.footnote)
        .foregroundStyle(Color.primary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private var oneRow: some View {
        HStack(spacing: 8) {
            words(alignment: .center)
            Spacer(minLength: 4)
            retryButton
        }
    }

    /// The icon and the words; the icon centred on them in the row, as it
    /// always was, and on their first line when "Try again" goes under them.
    private func words(alignment: VerticalAlignment) -> some View {
        HStack(alignment: alignment, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var retryButton: some View {
        Button(action: retry) {
            Text(FZStrings.string("feedzzie.action.retry"))
                .fontWeight(.semibold)
                .underline()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("\(identifier).retry")
    }
}

/// The words of the board's notice while it shows its saved copy: "Not
/// available right now. Ideas from Nov 8.", the day in the person's language,
/// with the year when it is not this one.
enum FZSavedCopyNotice {
    static func text(
        savedAt: Date,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        FZStrings.format("feedzzie.list.savedCopy.notice", day(savedAt, now: now, calendar: calendar, locale: locale))
    }

    /// The day of `date`, abbreviated, as the person's language writes it
    /// ("Nov 8", "8 nov", "8. Nov"), with the year when it is not `now`'s.
    /// A final period of the abbreviation goes: the sentence ends with its own.
    static func day(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone)
            .day()
            .month(.abbreviated)
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) {
            style = style.year()
        }
        var day = date.formatted(style)
        while day.hasSuffix(".") {
            day.removeLast()
        }
        return day
    }
}
