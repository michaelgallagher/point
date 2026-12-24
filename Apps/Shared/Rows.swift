/// How many rows a list folded to `limit` of its `count` shows: all of them when only one more
/// is left, as "Show all" would take as much room as that one does.
func rowsShown(of count: Int, limit: Int) -> Int { count <= limit + 1 ? count : limit }
