import Foundation

/// Fixed-size ring of the most recent poses. Step 2 (swing detection and
/// P1–P9 tagging) will read this history. Access from one queue only.
struct PoseBuffer {
    private var storage: [BodyPose] = []
    private var head = 0
    let capacity: Int

    init(capacity: Int) {
        self.capacity = capacity
        storage.reserveCapacity(capacity)
    }

    mutating func append(_ pose: BodyPose) {
        if storage.count < capacity {
            storage.append(pose)
        } else {
            storage[head] = pose
            head = (head + 1) % capacity
        }
    }

    /// Oldest first.
    var poses: [BodyPose] {
        storage.count < capacity ? storage : Array(storage[head...] + storage[..<head])
    }

    mutating func removeAll() {
        storage.removeAll(keepingCapacity: true)
        head = 0
    }
}
