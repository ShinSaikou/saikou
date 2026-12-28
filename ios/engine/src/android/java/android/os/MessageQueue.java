package android.os;

import java.util.Comparator;
import java.util.PriorityQueue;
import java.util.function.Predicate;

/** The messages of one {@link Looper}, handed out when they are due. */
public final class MessageQueue {
    private final PriorityQueue<Message> messages =
        new PriorityQueue<>(Comparator.<Message>comparingLong(m -> m.when).thenComparingLong(m -> m.order));
    private long order;
    private long front;
    private boolean quitting;

    synchronized boolean enqueue(Message message, long when, boolean atFront) {
        if (quitting) return false;
        message.when = when;
        message.order = atFront ? --front : ++order;
        messages.add(message);
        notifyAll();
        return true;
    }

    /** The next message once it is due, or null after the looper quit. */
    synchronized Message next() {
        while (true) {
            Message head = messages.peek();
            long now = SystemClock.uptimeMillis();
            if (head != null && head.when <= now) return messages.poll();
            if (quitting) return null;
            try {
                if (head == null) wait();
                else wait(head.when - now);
            } catch (InterruptedException ignored) {
                // A looper only ends by quitting.
            }
        }
    }

    synchronized void quit(boolean safely) {
        quitting = true;
        long now = SystemClock.uptimeMillis();
        messages.removeIf(m -> !safely || m.when > now);
        notifyAll();
    }

    synchronized void remove(Predicate<Message> which) {
        messages.removeIf(which);
    }

    synchronized boolean has(Predicate<Message> which) {
        return messages.stream().anyMatch(which);
    }

    public synchronized boolean isIdle() {
        Message head = messages.peek();
        return head == null || head.when > SystemClock.uptimeMillis();
    }
}
