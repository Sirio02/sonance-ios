import SwiftUI

/// Two facts on one line with a "·" between them; where they do not fit, one under the other without it: never a "·" left
/// at the end of a line. Font and colour come from the caller.
struct DotPair: View {
    let first: String
    let second: String

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(verbatim: first + " · " + second)
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: first)
                Text(verbatim: second)
            }
        }
    }
}
