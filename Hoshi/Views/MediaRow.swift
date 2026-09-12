//
//  MediaRow.swift
//  Hoshi
//
//  A titled, horizontally scrolling row of poster cards for a Discover category.
//

import SwiftUI

struct MediaRow: View {
    let title: String
    let items: [MediaCardItem]
    var onSelect: (MediaCardItem) -> Void = { _ in }

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal)

                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 16) {
                        ForEach(items) { item in
                            SearchResultCard(item: item)
                                .frame(width: 120)
                                .onTapGesture { onSelect(item) }
                        }
                    }
                    .padding(.horizontal)
                }
            }
        }
    }
}
