import UIKit

/// A table-driven controller built in code: a list of items, each one checkable.
public final class ChecklistViewController: UITableViewController {
    public var items: [String] = ["Write the brief", "Review the design", "Ship it"] { didSet { tableView.reloadData() } }
    public var checked: Set<Int> = [] { didSet { tableView.reloadData() } }
    public var onToggle: (Int, Bool) -> Void = { _, _ in }

    public init() { super.init(style: .insetGrouped) }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ChecklistViewController is built in code") }

    public override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "item")
    }

    public override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { items.count }

    public override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "item", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = items[indexPath.row]
        cell.contentConfiguration = content
        cell.accessoryType = checked.contains(indexPath.row) ? .checkmark : .none
        return cell
    }

    public override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let row = indexPath.row
        let isOn = !checked.contains(row)
        if isOn { checked.insert(row) } else { checked.remove(row) }
        onToggle(row, isOn)
    }
}
