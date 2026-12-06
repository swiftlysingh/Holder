import SwiftUI

@MainActor
final class HomeViewModel: ObservableObject {

	@Published var isAddingCard = false
	@Published var selectedCard: CardData?
	@Bindable var cardDataStore: CardDataStore
	var addCardStartMode: CardEditorStartMode = .scanner
	private var deepLinkTask: Task<Void, Never>?
	/// Held until the add-card sheet finishes dismissing so the details
	/// navigation does not overlap its presentation transition (#117).
	private var pendingCardSelection: CardData?

	init(cardDataStore: CardDataStore? = nil) {
		self.cardDataStore = cardDataStore ?? CardDataStore()
	}

	deinit {
		deepLinkTask?.cancel()
	}

	var appName: String? {
		Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
	}

	/// Handles deep link URL from widget (holder://card/{uuid})
	/// - Parameter onOpenedFromWidget: Invoked when a matching card is found and selected or queued.
	func handleDeepLink(_ url: URL, onOpenedFromWidget: (() -> Void)? = nil) {
		guard url.scheme == "holder",
			  url.host == "card",
			  let cardIDString = url.pathComponents.last,
			  let cardID = UUID(uuidString: cardIDString) else {
			return
		}

		deepLinkTask?.cancel()
		deepLinkTask = Task { @MainActor [weak self] in
			guard let self else { return }

			if cardDataStore.cardsByType.values.allSatisfy({ $0.isEmpty }) {
				await cardDataStore.loadCards()
			}

			await findAndSelectCard(by: cardID, onOpenedFromWidget: onOpenedFromWidget)
		}
	}

	@MainActor
	private func findAndSelectCard(
		by cardID: UUID,
		attempt: Int = 0,
		onOpenedFromWidget: (() -> Void)? = nil
	) async {
		guard !Task.isCancelled else { return }

		let maxAttempts = 5
		let baseDelay: UInt64 = 50_000_000

		if let card = cardDataStore.findCard(by: cardID) {
			selectCard(card)
			onOpenedFromWidget?()
			return
		}

		if attempt < maxAttempts {
			let delay = baseDelay * UInt64(1 << attempt)
			do {
				try await Task.sleep(nanoseconds: delay)
			} catch {
				return
			}
			await findAndSelectCard(
				by: cardID,
				attempt: attempt + 1,
				onOpenedFromWidget: onOpenedFromWidget
			)
		}
	}

	/// Defers navigation while the add-card sheet is presented or a saved
	/// card is waiting for its dismissal to finish.
	func selectCard(_ card: CardData) {
		if isAddingCard || pendingCardSelection != nil {
			pendingCardSelection = card
			return
		}
		selectedCard = card
	}

	/// Dismisses the add-card sheet and reveals `card` only after that
	/// presentation has finished tearing down.
	func finishAddingCard(selecting card: CardData) {
		pendingCardSelection = card
		isAddingCard = false
	}

	func revealPendingCardSelection() {
		guard let card = pendingCardSelection else { return }
		pendingCardSelection = nil
		selectedCard = card
	}
}
