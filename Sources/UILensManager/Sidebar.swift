import SwiftUI
import UILensCore
import UILensRuntime

/// Search, tag and platform filters, and the story tree (KMP `Sidebar`).
public struct SidebarView: View {
    @Bindable var state: ManagerState
    public init(state: ManagerState) { self.state = state }

    public var body: some View {
        VStack(spacing: 0) {
            if state.registry.stories.isEmpty {
                ContentUnavailableView("No stories yet.", systemImage: "square.dashed",
                                       description: Text("Register a stories type in the catalog's registry."))
            } else {
                TagFilter(state: state).padding(.horizontal, 10).padding(.bottom, 6)
                let nodes = state.tree
                if nodes.isEmpty {
                    ContentUnavailableView.search(text: state.search)
                        .overlay(alignment: .top) { Text("No story matches.").font(ManagerType.body).padding(.top, 8) }
                } else {
                    List(selection: $state.selected) {
                        ForEach(nodes) { CatalogRows(node: $0, state: state) }
                    }
                    .listStyle(.sidebar)
                    .accessibilityIdentifier("uilens.tree")
                }
            }
        }
        .searchable(text: $state.search, placement: .sidebar, prompt: "Search stories")
        .navigationTitle(state.title)
    }
}

/// A group row with its children, foldable, with a story count (KMP `CatalogRows`).
struct CatalogRows: View {
    let node: CatalogNode
    let state: ManagerState

    var body: some View {
        DisclosureGroup(isExpanded: Binding(
            get: { !state.collapsed.contains(node.path) || !state.search.isEmpty },
            set: { open in if open { state.collapsed.remove(node.path) } else { state.collapsed.insert(node.path) } }
        )) {
            ForEach(node.children) { CatalogRows(node: $0, state: state) }
            ForEach(node.stories, id: \.self) { id in
                if let story = state.registry.story(id) { TreeRowView(story: story, platforms: state.registry.platforms).tag(id) }
            }
        } label: {
            HStack {
                Text(node.name).font(ManagerType.callout)
                Spacer()
                Text("\(node.count)").font(ManagerType.caption).foregroundStyle(ManagerColors.textSecondary).monospacedDigit()
            }
        }
    }
}

/// One story row: name, state mark and toolkit badge (KMP `TreeRow`).
public struct TreeRowView: View {
    let story: RegisteredStory
    let platforms: [ApplePlatform]
    public init(story: RegisteredStory, platforms: [ApplePlatform] = ApplePlatform.current) { (self.story, self.platforms) = (story, platforms) }
    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(story.problems.isEmpty ? ManagerColors.textSecondary : ManagerColors.statusError).frame(width: 14)
            Text(story.displayName).font(ManagerType.body).lineLimit(1)
            StateMark(story.entry.state)
            Spacer(minLength: 4)
            SourceBadge(story.apple.source)
        }
        .accessibilityIdentifier("uilens.story.\(story.id.value)")
    }

    var icon: String {
        if !story.problems.isEmpty { return "exclamationmark.triangle" }
        if !story.apple.platforms.contains(where: platforms.contains) { return "nosign" }
        return story.entry.viewport == nil ? "square.on.square" : "rectangle.inset.filled"
    }
}

/// Tag chips and platform filter (KMP `TagFilter`).
public struct TagFilter: View {
    @Bindable var state: ManagerState
    public init(state: ManagerState) { self.state = state }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(ApplePlatform.allCases, id: \.self) { platform in
                        Toggle(platform.rawValue, isOn: Binding(
                            get: { state.platforms.contains(platform) },
                            set: { on in if on { state.platforms.insert(platform) } else { state.platforms.remove(platform) } }))
                    }
                } label: {
                    Label(state.platforms.isEmpty || state.platforms.count == ApplePlatform.allCases.count ? "All platforms" : state.platforms.sorted().map(\.rawValue).joined(separator: ", "),
                          systemImage: "line.3.horizontal.decrease.circle")
                        .font(ManagerType.small)
                }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #endif
                .fixedSize()
                ForEach(state.allTags, id: \.self) { tag in
                    Chip(tag, isOn: state.tags.contains(tag)) {
                        if state.tags.contains(tag) { state.tags.remove(tag) } else { state.tags.insert(tag) }
                    }
                }
            }
        }
    }
}
