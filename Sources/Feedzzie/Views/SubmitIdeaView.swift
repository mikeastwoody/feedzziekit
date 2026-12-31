import SwiftUI

/// Sheet form to submit a new idea: a required title, a description, an email
/// field shown/required per ``FeedzzieConfig/emailField`` and, with
/// ``FeedzzieConfig/requiresRulesAcceptance``, the board's rules, in the words
/// that match what the board does with a new idea (``rulesKey(for:)``), which
/// they follow while the form is open. Until the user agrees to them, with
/// their first idea, "Submit" stays disabled. With
/// ``FeedzzieConfig/showBranding``, the branding footer ends the form: at the
/// sheet's foot while the form is shorter than the sheet (from iOS 18), after
/// the last field otherwise. It is never pinned, and the keyboard covers it
/// rather than lifting it.
///
/// The description is optional unless the board's `/config` has
/// `require_description` on (``BoardDescriptionRequirement``): the field then
/// reads "Description" without "(optional)", its footer says it is required,
/// with its minimum of 20 characters and a count of those typed, as the web
/// widget does, and "Submit" stays disabled until it is long enough.
///
/// Submission is delegated to the shared ``FeedbackListVM`` so the new idea is
/// inserted into the list. On success the sheet dismisses itself; on a failure
/// it stays, with what the user wrote, and says why in an alert (for a 429,
/// that no more ideas can be sent for now and about when to try again). An idea
/// that gets no answer closes the sheet too, and the board says it will be sent:
/// it waits on the device. Every attempt of one draft carries the same
/// `Idempotency-Key`, so the server stores the draft once. Its bar says
/// "Cancel" and "Submit" in words, and while it holds text a swipe down does
/// not close it: "Cancel" asks before discarding.
@available(iOS 16, macOS 13, *)
struct SubmitIdeaView: View {
    @ObservedObject var viewModel: FeedbackListVM
    let tint: Color

    @ObservedObject private var moderation: BoardModerationStore
    @ObservedObject private var board: BoardApproval
    @ObservedObject private var descriptionRequirement: BoardDescriptionRequirement

    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var description: String
    @State private var email = ""
    @State private var acceptsRules = false
    @State private var showDiscardConfirm = false
    /// The `Idempotency-Key` of this draft: the same on every attempt to send
    /// it, and when it is sent again later.
    @State private var draftKey = UUID().uuidString
    /// Room above the branding footer that takes it to the sheet's foot while
    /// the form is shorter than the sheet (``FZFormFootRoom``).
    @State private var brandingRoom: CGFloat = 0

    /// - Parameters:
    ///   - title, description: the form's starting state, for its previews
    ///     and renders; a new form starts empty.
    init(
        viewModel: FeedbackListVM,
        tint: Color,
        moderation: BoardModerationStore = .shared,
        board: BoardApproval = .shared,
        descriptionRequirement: BoardDescriptionRequirement = .shared,
        title: String = "",
        description: String = ""
    ) {
        self.viewModel = viewModel
        self.tint = tint
        self.moderation = moderation
        self.board = board
        self.descriptionRequirement = descriptionRequirement
        _title = State(initialValue: title)
        _description = State(initialValue: description)
    }

    private var emailRequirement: FeedzzieConfig.EmailFieldRequirement {
        Feedzzie.config.emailField
    }

    /// `true` when the user has typed anything worth confirming before discarding.
    private var isDirty: Bool {
        [title, description, email].contains {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Whether the form shows the board's rules.
    private var showsRules: Bool {
        Feedzzie.config.requiresRulesAcceptance
    }

    /// Whether the user still has to agree to the rules: they show, and the
    /// user has not agreed to this version of them with an earlier idea.
    var asksForRules: Bool {
        showsRules && moderation.needsRulesAcceptance()
    }

    /// The board rules the form shows, by what the board's `/config` says of
    /// `require_approval` (``BoardApproval``).
    var rulesText: String {
        FZStrings.string(Self.rulesKey(for: board.setting))
    }

    /// The catalog key of the board rules for a board whose `/config` says
    /// `setting` of `require_approval`. The three texts ask the same of the
    /// user, under one ``BoardModerationStore/rulesVersion``:
    /// - `true`: `feedzzie.rules.body`, which says the team reviews every idea
    ///   before it is public. The server holds each new idea for approval.
    /// - `false`: `feedzzie.rules.body.noReview`, which says an idea is public
    ///   as soon as it is sent. The server publishes it at once, so the form
    ///   promises no review.
    /// - Left out by a `/config` that answered, from a server that predates
    ///   the field: `feedzzie.rules.body`, the text of 0.3.0, so an app on it
    ///   shows the same rules as with 0.3.0, the ones its users agreed to.
    /// - ``BoardApproval/Setting/unknown``, while `/config` has not answered
    ///   or after it failed: `feedzzie.rules.body.unknownApproval`, the rules
    ///   without the review, which say nothing of when an idea is public.
    static func rulesKey(for setting: BoardApproval.Setting) -> String {
        switch setting {
        case .answered(requireApproval: true?), .answered(requireApproval: nil):
            "feedzzie.rules.body"
        case .answered(requireApproval: false?):
            "feedzzie.rules.body.noReview"
        case .unknown:
            "feedzzie.rules.body.unknownApproval"
        }
    }

    /// Whether the board asks for a description with each idea.
    var requiresDescription: Bool {
        descriptionRequirement.isRequired
    }

    private var canSubmit: Bool {
        Self.canSubmit(
            title: title,
            email: email,
            emailRequirement: emailRequirement,
            isSubmitting: viewModel.isSubmitting,
            asksForRules: asksForRules,
            acceptsRules: acceptsRules,
            description: description,
            requiresDescription: requiresDescription
        )
    }

    /// "Submit" is enabled with a title, an email when it is required, a
    /// description of at least ``BoardDescriptionRequirement/minimumLength``
    /// characters when the board requires one, no submission in flight and,
    /// while the form asks for them, the rules agreed to.
    static func canSubmit(
        title: String,
        email: String,
        emailRequirement: FeedzzieConfig.EmailFieldRequirement,
        isSubmitting: Bool,
        asksForRules: Bool,
        acceptsRules: Bool,
        description: String = "",
        requiresDescription: Bool = false
    ) -> Bool {
        let hasTitle = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasEmail = !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let emailOK = emailRequirement != .required || hasEmail
        let descriptionOK = !requiresDescription || BoardDescriptionRequirement.isLongEnough(description)
        let rulesOK = !asksForRules || acceptsRules
        return hasTitle && emailOK && descriptionOK && rulesOK && !isSubmitting
    }

    /// The description field's placeholder: without "(optional)" when the
    /// board requires one.
    static func descriptionPlaceholder(requiresDescription: Bool) -> String {
        FZStrings.string(requiresDescription
                         ? "feedzzie.submit.field.descriptionRequired"
                         : "feedzzie.submit.field.description")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(FZStrings.string("feedzzie.submit.field.title"), text: $title, axis: .vertical)
                        .lineLimit(1...3)
                        .accessibilityIdentifier("feedzzie.submit.title")
                    TextField(
                        Self.descriptionPlaceholder(requiresDescription: requiresDescription),
                        text: $description,
                        axis: .vertical
                    )
                    .lineLimit(3...8)
                    .accessibilityIdentifier("feedzzie.submit.description")
                } header: {
                    Text(FZStrings.string("feedzzie.submit.section.idea"))
                } footer: {
                    if requiresDescription {
                        descriptionFooter
                    }
                }

                if emailRequirement != .none {
                    emailSection
                }

                if showsRules {
                    rulesSection
                }

                if Feedzzie.config.showBranding {
                    brandingSection
                }
            }
            // Dragging the form down puts the keyboard away, so the rules and
            // "Submit" show again.
            .scrollDismissesKeyboard(.interactively)
            .modifier(FZFormFootRoom(room: $brandingRoom))
            .navigationTitle(FZStrings.string("feedzzie.submit.title"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #elseif os(macOS)
            // macOS's default form style puts each label in a column beside
            // its field; grouped is the style of the iOS form.
            .formStyle(.grouped)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    FZToolbarRoleButton(.cancel, title: FZStrings.string("feedzzie.action.cancel")) {
                        if isDirty { showDiscardConfirm = true } else { dismiss() }
                    }
                    .accessibilityIdentifier("feedzzie.submit.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    submitButton
                }
            }
            .tint(tint)
        }
        // Guard against losing a typed draft to an accidental swipe-down or Cancel.
        .interactiveDismissDisabled(isDirty)
        // The alert has to show from here: from the board, it would close this
        // sheet and lose what the user wrote.
        .modifier(FZBoardErrorAlert(board: viewModel))
        .alert(
            FZStrings.string("feedzzie.submit.discard.title"),
            isPresented: $showDiscardConfirm
        ) {
            Button(FZStrings.string("feedzzie.submit.discard.keep"), role: .cancel) { }
            Button(FZStrings.string("feedzzie.submit.discard.confirm"), role: .destructive) {
                dismiss()
            }
        }
    }

    // That the board requires the description, with its minimum, and how
    // many characters of it are typed: "12/20" until it is long enough, a
    // check mark from then on.
    private var descriptionFooter: some View {
        let minimum = BoardDescriptionRequirement.minimumLength
        let count = BoardDescriptionRequirement.length(of: description)
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(FZStrings.format("feedzzie.submit.description.minimum", minimum))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Group {
                if count >= minimum {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.primary)
                } else {
                    Text(verbatim: "\(count)/\(minimum)")
                        .monospacedDigit()
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(FZStrings.format("feedzzie.submit.description.count", count, minimum))
            .accessibilityIdentifier("feedzzie.submit.description.count")
        }
    }

    @ViewBuilder
    private var emailSection: some View {
        Section {
            TextField(FZStrings.string("feedzzie.submit.field.email"), text: $email)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                #endif
                .disableAutocorrection(true)
                .accessibilityIdentifier("feedzzie.submit.email")
        } header: {
            Text(FZStrings.string("feedzzie.submit.field.email"))
        } footer: {
            Text(emailRequirement == .required
                 ? FZStrings.string("feedzzie.submit.email.required")
                 : FZStrings.string("feedzzie.submit.email.optional"))
        }
    }

    // The rules and, until the user agrees to them with an idea, the switch
    // that enables "Submit". Agreed once, only the rules show.
    private var rulesSection: some View {
        Section {
            Text(rulesText)
                .font(.subheadline)
                .accessibilityIdentifier("feedzzie.submit.rules")
            if asksForRules {
                Toggle(FZStrings.string("feedzzie.rules.accept"), isOn: $acceptsRules)
                    .accessibilityIdentifier("feedzzie.submit.rules.accept")
            }
        } header: {
            Text(FZStrings.string("feedzzie.rules.title"))
        }
    }

    // The branding footer after every field, on the form's background, at the
    // sheet's foot while the form is shorter than the sheet: the room above it
    // is its section's header, so the footer's own row, the one VoiceOver
    // reads, keeps its height. It scrolls with the fields, so it never covers
    // one nor rides above the keyboard.
    private var brandingSection: some View {
        Section {
            FeedzzieBrandingFooter()
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
        } header: {
            Color.clear
                .frame(height: brandingRoom)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var submitButton: some View {
        if viewModel.isSubmitting {
            ProgressView()
        } else {
            FZToolbarRoleButton(.confirm, title: FZStrings.string("feedzzie.action.submit"), fill: tint) {
                Task {
                    let outcome = await viewModel.submitIdea(
                        title: title,
                        description: description,
                        email: email,
                        acceptingRulesVersion: asksForRules ? BoardModerationStore.rulesVersion : nil,
                        idempotencyKey: draftKey
                    )
                    if Self.closes(after: outcome) { dismiss() }
                }
            }
            .disabled(!canSubmit)
            .accessibilityIdentifier("feedzzie.submit.confirm")
        }
    }
}

@available(iOS 16, macOS 13, *)
extension SubmitIdeaView {
    /// Whether the form closes after sending ended with `outcome`: when the
    /// idea was sent or waits to be sent. A refusal, a 429 included, keeps
    /// it open with what the user wrote, its reason in an alert.
    static func closes(after outcome: FeedbackListVM.SubmitOutcome) -> Bool {
        switch outcome {
        case .sent, .savedToSend: true
        case .failed: false
        }
    }
}

@available(iOS 16, macOS 13, *)
#Preview("Submit") {
    SubmitIdeaView(viewModel: FeedbackListVM(), tint: .indigo)
}
