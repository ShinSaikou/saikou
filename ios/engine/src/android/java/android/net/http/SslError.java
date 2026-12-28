package android.net.http;

import android.net.http.SslCertificate;

/** A page whose certificate was refused. Only named in signatures: the app's web views judge their own. */
public class SslError {
    public static final int SSL_NOTYETVALID = 0;
    public static final int SSL_EXPIRED = 1;
    public static final int SSL_IDMISMATCH = 2;
    public static final int SSL_UNTRUSTED = 3;
    public static final int SSL_DATE_INVALID = 4;
    public static final int SSL_INVALID = 5;

    private final int error;
    private final SslCertificate certificate;
    private final String url;

    public SslError(int error, SslCertificate certificate, String url) {
        this.error = error;
        this.certificate = certificate;
        this.url = url;
    }

    public boolean hasError(int error) {
        return this.error == error;
    }

    public int getPrimaryError() {
        return error;
    }

    public SslCertificate getCertificate() {
        return certificate;
    }

    public String getUrl() {
        return url;
    }
}
