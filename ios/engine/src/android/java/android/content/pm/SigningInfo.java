package android.content.pm;

public final class SigningInfo {
    private final Signature[] current;
    private final Signature[] history;

    /** {@code history}: the certificates one signer has used, oldest first, the current one last. */
    public SigningInfo(Signature[] current, Signature[] history) {
        this.current = current;
        this.history = history;
    }

    public boolean hasMultipleSigners() {
        return current.length > 1;
    }

    public boolean hasPastSigningCertificates() {
        return history.length > 1;
    }

    public Signature[] getApkContentsSigners() {
        return current;
    }

    public Signature[] getSigningCertificateHistory() {
        return hasMultipleSigners() ? null : history;
    }
}
