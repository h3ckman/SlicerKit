// SPDX-License-Identifier: MPL-2.0
import SwiftUI

/// An error the way SlicerKit describes it: what happened, why, and what to try.
struct FailureView: View {
    let failure: Failure

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(failure.description, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            if let reason = failure.reason {
                Text(reason).font(.callout)
            }
            if let suggestion = failure.suggestion {
                Text(suggestion).font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}
