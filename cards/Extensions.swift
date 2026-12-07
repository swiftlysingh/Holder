import SwiftUI

extension String {
	nonisolated func maskedCardNumber() -> String {
		let digits = filter(\.isNumber)
		guard !digits.isEmpty else { return "No number" }
		return "•••• \(digits.suffix(4))"
	}

	nonisolated func getCardNetwork() -> CardNetwork {
		guard let number = UInt(self.replacingOccurrences(of: " ", with: "")) else {return .other}
		
		let first1 = number.firstDigits(count: 1)
		let first2Digits = number.firstDigits(count: 2)
		let first3Digits = number.firstDigits(count: 3)
		let first4Digits = number.firstDigits(count: 4)
		let first6Digits = number.firstDigits(count: 6)
		
		if first1 == 4 {
			return .visa
		}
		else if first2Digits == 34 || first2Digits == 37 {
			return .amex
		}
		else if (first2Digits >= 51 && first2Digits <= 55) ||
			(first4Digits >= 2221 && first4Digits <= 2720) {
			return .master
		}
		else if first4Digits == 6011 || first2Digits == 65 ||
			(first3Digits >= 644 && first3Digits <= 649) ||
			(first6Digits >= 622126 && first6Digits <= 622925) {
			return .discover
		}
		else if first4Digits >= 3528 && first4Digits <= 3589 {
			return .jcb
		}
		else if (first3Digits >= 300 && first3Digits <= 305) || first3Digits == 309 ||
			first2Digits == 36 || (first2Digits >= 38 && first2Digits <= 39) {
			return .diners
		}
		// After Discover, which owns 622126–622925.
		else if first2Digits == 62 {
			return .unionPay
		}
		else if (first2Digits == 60 && first4Digits != 6011) ||
			(first4Digits >= 5085 && first4Digits <= 5089) ||
			first2Digits == 81 || first2Digits == 82 {
			return .rupay
		}
		else {
			return .other
		}
	}
}
extension UInt {
	nonisolated func firstDigits(count: Int) -> UInt {
		if self == 0 || count <= 0 {
			return 0
		}
		let digits = Int(log10(Double(self)))
		if digits + 1 <= count {
			return self
		}
		let divisor = UInt(pow(10.0, Double(digits - count + 1)))
		return self / divisor
	}

}

enum HangSafeUI {
	/// Use when publishing stored cards or swapping Text-heavy trees so layout
	/// does not run through SwiftUI's text animation provider on the main thread.
	static func dataCommitTransaction() -> Transaction {
		var transaction = Transaction()
		transaction.disablesAnimations = true
		return transaction
	}

	static func withoutTextAnimation(_ updates: () -> Void) {
		withTransaction(dataCommitTransaction(), updates)
	}
}

extension View {
	@ViewBuilder func `if`<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
		if condition {
			transform(self)
		} else {
			self
		}
	}

	/// Skip glyph interpolation. Animating `Text` through
	/// `SwiftUITextAnimationProvider` / `SwiftUICoreTextAnimationProvider`
	/// can block the main thread for seconds.
	func withoutInterpolatingText() -> some View {
		contentTransition(.identity)
	}
}
