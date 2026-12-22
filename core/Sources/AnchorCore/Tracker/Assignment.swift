import Foundation

/// The pairs of rows and columns with the lowest total cost, where leaving a row and a column
/// unpaired costs `limit` (the Hungarian method with potentials). Only pairs below `limit` are
/// returned, in row order. Equal totals always give the same pairs.
func cheapestPairs(_ cost: [[Double]], limit: Double) -> [(row: Int, column: Int)] {
    guard let columns = cost.first?.count, columns > 0 else { return [] }
    // The method below needs at least as many columns as rows.
    guard cost.count <= columns else {
        let flipped = (0..<columns).map { column in cost.map { $0[column] } }
        return cheapestPairs(flipped, limit: limit)
            .map { (row: $0.column, column: $0.row) }
            .sorted { $0.row < $1.row }
    }
    // Rows and columns count from 1; column 0 holds the row being placed.
    var rowPotential = [Double](repeating: 0, count: cost.count + 1)
    var columnPotential = [Double](repeating: 0, count: columns + 1)
    var rowOf = [Int](repeating: 0, count: columns + 1)
    for row in 1...cost.count {
        rowOf[0] = row
        var column = 0
        var slack = [Double](repeating: .infinity, count: columns + 1)
        var previous = [Int](repeating: 0, count: columns + 1)
        var visited = [Bool](repeating: false, count: columns + 1)
        repeat {
            visited[column] = true
            let current = rowOf[column]
            var step = Double.infinity
            var next = 0
            for j in 1...columns where !visited[j] {
                // A pair at or above the limit is worth no more than no pair.
                let gain = min(cost[current - 1][j - 1] - limit, 0)
                let reduced = gain - rowPotential[current] - columnPotential[j]
                if reduced < slack[j] {
                    slack[j] = reduced
                    previous[j] = column
                }
                if slack[j] < step {
                    step = slack[j]
                    next = j
                }
            }
            for j in 0...columns {
                if visited[j] {
                    rowPotential[rowOf[j]] += step
                    columnPotential[j] -= step
                } else {
                    slack[j] -= step
                }
            }
            column = next
        } while rowOf[column] != 0
        while column != 0 {
            rowOf[column] = rowOf[previous[column]]
            column = previous[column]
        }
    }
    return (1...columns)
        .filter { rowOf[$0] != 0 && cost[rowOf[$0] - 1][$0 - 1] < limit }
        .map { (row: rowOf[$0] - 1, column: $0 - 1) }
        .sorted { $0.row < $1.row }
}
