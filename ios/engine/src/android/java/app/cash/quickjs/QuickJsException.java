package app.cash.quickjs;

public final class QuickJsException extends RuntimeException {
    public QuickJsException(String detailMessage) {
        super(detailMessage);
    }

    public QuickJsException(String detailMessage, String jsStackTrace) {
        super(jsStackTrace == null || jsStackTrace.isBlank() ? detailMessage : detailMessage + "\n" + jsStackTrace);
    }
}
