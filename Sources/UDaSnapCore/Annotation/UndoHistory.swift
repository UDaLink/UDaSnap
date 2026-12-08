import Foundation

/// 通用的“操作前快照”撤销栈。
///
/// 只负责保存状态、截断历史、维护 redo，不关心状态是对象数组还是整张图 +
/// 对象。标注文档和立即截图模型共用这一份语义，避免两套撤销逻辑慢慢分叉。
package struct UndoHistory<State> {
    private var undoStack: [State] = []
    private var redoStack: [State] = []
    private let limit: Int

    package init(limit: Int) {
        self.limit = max(1, limit)
    }

    package var canUndo: Bool { !undoStack.isEmpty }
    package var canRedo: Bool { !redoStack.isEmpty }

    /// 在修改状态前调用一次。连续拖动只在开始时调用，不要每帧调用。
    package mutating func checkpoint(_ state: State) {
        undoStack.append(state)
        if undoStack.count > limit {
            undoStack.removeFirst(undoStack.count - limit)
        }
        redoStack.removeAll()
    }

    /// 返回上一个状态；`current` 会被压入 redo。
    package mutating func undo(current: State) -> State? {
        guard let snapshot = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return snapshot
    }

    /// 返回重做后的状态；`current` 会被压回 undo。
    package mutating func redo(current: State) -> State? {
        guard let snapshot = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return snapshot
    }

    package mutating func removeAll() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
