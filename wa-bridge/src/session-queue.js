// Serialize lifecycle transitions for a sid, not message delivery or QR polling.
export function serializeBySession() {
  const pending = new Map();
  return function schedule(sid, action) {
    const previous = pending.get(sid) ?? Promise.resolve();
    const current = previous.then(action);
    const release = () => {
      if (pending.get(sid) === tail) pending.delete(sid);
    };
    const tail = current.then(release, release);
    pending.set(sid, tail);
    return current;
  };
}
