import SafariServices
import SwiftUI

private extension Date {
    var startOfDay: Date { Calendar.current.startOfDay(for: self) }
}

/// Book tab: live sailings straight from the till (QuayPOS), paid by Stripe.
/// Adults £20, children £15, under-3s free — the till's own pricing.
struct BookView: View {
    @State private var sailings: [TillSailing] = []
    @State private var isLoadingSailings = true
    @State private var loadError: String?
    @State private var selectedDay: Date?
    @State private var sailingId: String?
    @State private var adults = 2
    @State private var children = 0
    @State private var underThrees = 0
    @State private var name = ""
    @State private var email = ""
    @State private var phone = ""
    @State private var isSubmitting = false
    @State private var checkoutURL: URL?
    @State private var errorMessage: String?

    private var dayOptions: [Date] {
        Array(Set(sailings.compactMap { $0.departureDate?.startOfDay })).sorted()
    }

    private var daySailings: [TillSailing] {
        guard let selectedDay else { return [] }
        return sailings
            .filter { $0.departureDate?.startOfDay == selectedDay }
            .sorted { ($0.departureDate ?? .distantFuture) < ($1.departureDate ?? .distantFuture) }
    }

    private var selectedSailing: TillSailing? { sailings.first { $0.id == sailingId } }

    private var total: Double {
        Double(adults) * 20 + Double(children) * 15
    }

    private var passengerCount: Int { adults + children + underThrees }

    private var canSubmit: Bool {
        sailingId != nil
            && (1...50).contains(passengerCount)
            && name.trimmingCharacters(in: .whitespaces).count > 1
            && email.contains("@") && email.contains(".")
    }

    private static let apiDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_GB_POSIX")
        return f
    }()

    private static let apiTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        f.locale = Locale(identifier: "en_GB_POSIX")
        return f
    }()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Book a Cruise")
                            .font(.system(size: 34, weight: .heavy))
                            .foregroundStyle(Theme.text)
                        Text("Live availability · Secure payment by Stripe")
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.textMuted)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)

                    stepHeader(1, "Choose a day")
                    if isLoadingSailings {
                        HStack {
                            Spacer()
                            ProgressView().padding(.vertical, 28)
                            Spacer()
                        }
                    } else if let loadError {
                        VStack(spacing: 10) {
                            Text(loadError)
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.textMuted)
                                .multilineTextAlignment(.center)
                            Button("Try again") { Task { await loadSailings() } }
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Theme.sea)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(dayOptions, id: \.self) { day in
                                    dayChip(day)
                                }
                            }
                        }
                        .contentMargins(.horizontal, 16, for: .scrollContent)
                    }

                    stepHeader(2, "Choose a sailing time")
                    timesSection

                    stepHeader(3, "Passengers")
                    VStack(spacing: 0) {
                        paxRow(label: "Adults", sub: "£20.00 each", value: $adults)
                        Divider().background(Theme.border).padding(.horizontal, 14)
                        paxRow(label: "Children", sub: "£15.00 each (under 16)", value: $children)
                        Divider().background(Theme.border).padding(.horizontal, 14)
                        paxRow(label: "Under-3s", sub: "Free (on a lap)", value: $underThrees)
                    }
                    .puffinCard(radius: 16, fill: .white)
                    .padding(.horizontal, 16)

                    stepHeader(4, "Your details")
                    VStack(spacing: 10) {
                        field(icon: "person", placeholder: "Full name", text: $name)
                            .textInputAutocapitalization(.words)
                        field(icon: "envelope", placeholder: "Email", text: $email)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                        field(icon: "phone", placeholder: "Phone (optional)", text: $phone)
                            .keyboardType(.phonePad)
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .background(Theme.bg)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) { footer }
            .toolbar(.hidden, for: .navigationBar)
            .refreshable { await loadSailings() }
            .task { if sailings.isEmpty { await loadSailings() } }
            .sheet(item: $checkoutURL) { url in
                SafariView(url: url)
            }
            .alert("Booking error", isPresented: .init(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )) {
                Button("OK", role: .cancel) { errorMessage = nil }
            } message: {
                Text(errorMessage ?? "")
            }
        }
    }

    // MARK: - Loading

    private func loadSailings() async {
        loadError = nil
        do {
            sailings = try await BookingAPI.fetchTillSailings()
            isLoadingSailings = false
            if selectedDay == nil {
                selectedDay = dayOptions.first
            }
            // Drop the selection if the chosen sailing was taken meanwhile.
            if sailingId != nil && selectedSailing == nil {
                sailingId = nil
            }
        } catch {
            isLoadingSailings = false
            loadError = "Couldn't reach the booking system. Check your connection and try again."
        }
    }

    // MARK: - Pieces

    private func stepHeader(_ number: Int, _ label: String) -> some View {
        HStack(spacing: 10) {
            Text("\(number)")
                .font(.system(size: 11, weight: .heavy))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Theme.sea)
                .clipShape(.circle)
            Text(label)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 16)
        .padding(.top, 24)
        .padding(.bottom, 10)
    }

    private func dayChip(_ day: Date) -> some View {
        let isActive = day == selectedDay
        return Button {
            selectedDay = day
            sailingId = nil
        } label: {
            VStack(spacing: 2) {
                Text(day.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isActive ? .white : Theme.textMuted)
                Text(day.formatted(.dateTime.day()))
                    .font(.system(size: 22, weight: .heavy))
                    .foregroundStyle(isActive ? .white : Theme.text)
                Text(day.formatted(.dateTime.month(.abbreviated)))
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isActive ? .white : Theme.textMuted)
            }
            .frame(width: 64)
            .padding(.vertical, 12)
            .background(isActive ? Theme.sea : .white)
            .clipShape(.rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14).stroke(isActive ? Theme.sea : Theme.border, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var timesSection: some View {
        if isLoadingSailings || loadError != nil {
            EmptyView()
        } else if selectedDay == nil {
            Text("Pick a day to see sailings.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.textMuted)
                .padding(.horizontal, 20)
        } else if daySailings.isEmpty {
            Text("No sailings left on that day — try another.")
                .font(.system(size: 14))
                .foregroundStyle(Theme.textMuted)
                .padding(.horizontal, 20)
        } else {
            VStack(spacing: 8) {
                ForEach(daySailings) { sailing in
                    sailingRow(sailing)
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func sailingRow(_ sailing: TillSailing) -> some View {
        let selected = sailing.id == sailingId
        let time = sailing.departureDate.map(Self.apiTimeFormatter.string(from:)) ?? ""
        return Button {
            sailingId = sailing.id
        } label: {
            HStack(spacing: 12) {
                Text(time)
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(selected ? .white : Theme.sea)
                VStack(alignment: .leading, spacing: 2) {
                    Text(sailing.cruiseName)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(selected ? .white : Theme.text)
                    Text("\(sailing.remaining) space\(sailing.remaining == 1 ? "" : "s") left")
                        .font(.system(size: 12))
                        .foregroundStyle(selected ? .white.opacity(0.8) : Theme.textMuted)
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.sea : .white)
            .clipShape(.rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(selected ? Theme.sea : Theme.border, lineWidth: 1.5)
            }
        }
        .buttonStyle(.plain)
    }

    private func paxRow(label: String, sub: String, value: Binding<Int>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.system(size: 15, weight: .bold)).foregroundStyle(Theme.text)
                if !sub.isEmpty {
                    Text(sub).font(.system(size: 12)).foregroundStyle(Theme.textMuted)
                }
            }
            Spacer()
            Button { value.wrappedValue = max(0, value.wrappedValue - 1) } label: {
                Image(systemName: "minus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.sea)
                    .frame(width: 32, height: 32)
                    .background(Theme.foam)
                    .clipShape(.circle)
            }
            Text("\(value.wrappedValue)")
                .font(.system(size: 16, weight: .heavy))
                .foregroundStyle(Theme.text)
                .frame(minWidth: 24)
            Button {
                if passengerCount < 50 { value.wrappedValue += 1 }
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.sea)
                    .frame(width: 32, height: 32)
                    .background(Theme.foam)
                    .clipShape(.circle)
            }
        }
        .padding(14)
    }

    private func field(icon: String, placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(Theme.textMuted)
            TextField(placeholder, text: text)
                .font(.system(size: 15))
                .foregroundStyle(Theme.text)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .background(.white)
        .clipShape(.rect(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 1) }
    }

    private var footer: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("TOTAL")
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.5)
                    .foregroundStyle(Theme.textMuted)
                Text("£\(total, specifier: "%.2f")")
                    .font(.system(size: 24, weight: .heavy))
                    .foregroundStyle(Theme.text)
            }
            Spacer()
            Button { Task { await submit() } } label: {
                HStack(spacing: 8) {
                    if isSubmitting {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "creditcard.fill")
                        Text("Pay & Book").font(.system(size: 15, weight: .heavy))
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 22)
                .padding(.vertical, 14)
                .background(Theme.sea)
                .clipShape(.rect(cornerRadius: 14))
            }
            .disabled(!canSubmit || isSubmitting)
            .opacity(canSubmit && !isSubmitting ? 1 : 0.5)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.white)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private func submit() async {
        guard canSubmit, let sailing = selectedSailing, let departure = sailing.departureDate else { return }
        isSubmitting = true
        defer { isSubmitting = false }

        let generator = UIImpactFeedbackGenerator(style: .medium)
        generator.impactOccurred()

        let dayStamp = Self.apiDayFormatter.string(from: departure)
        let timeStamp = Self.apiTimeFormatter.string(from: departure)
        do {
            let response = try await BookingAPI.createCheckout(
                CheckoutRequest(
                    cruiseId: sailing.id,
                    cruiseName: sailing.cruiseName,
                    date: dayStamp,
                    time: timeStamp,
                    adults: adults,
                    children: children,
                    customerName: name.trimmingCharacters(in: .whitespaces),
                    customerEmail: email.trimmingCharacters(in: .whitespaces),
                    customerPhone: phone.trimmingCharacters(in: .whitespaces),
                    sailingId: sailing.id,
                    underThrees: underThrees
                )
            )
            if let url = URL(string: response.url) {
                checkoutURL = url
            } else {
                errorMessage = "The payment page could not be opened."
            }
        } catch {
            let description = error.localizedDescription
            if description.contains("sailing_unavailable") {
                errorMessage = "That sailing just filled up or the hold expired. Please pick another time."
                await loadSailings()
            } else if description.contains("booking_temporarily_unavailable") {
                errorMessage = "Booking is temporarily unavailable. Please try again shortly."
            } else {
                errorMessage = description
            }
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// In-app Safari used for the Stripe checkout hand-off.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
