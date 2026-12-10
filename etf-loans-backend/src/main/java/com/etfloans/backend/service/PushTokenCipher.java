package com.etfloans.backend.service;

import javax.crypto.Cipher;
import javax.crypto.Mac;
import javax.crypto.spec.GCMParameterSpec;
import javax.crypto.spec.SecretKeySpec;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.GeneralSecurityException;
import java.security.MessageDigest;
import java.security.SecureRandom;
import java.util.Arrays;
import java.util.Base64;
import java.util.UUID;

public final class PushTokenCipher {
    public static final short KEY_VERSION = 1;
    private static final int NONCE_BYTES = 12;
    private final SecureRandom random = new SecureRandom();
    private final SecretKeySpec encryptionKey;
    private final SecretKeySpec fingerprintKey;

    public PushTokenCipher(String encryption, String fingerprint) {
        byte[] encryptionBytes = Base64.getDecoder().decode(encryption);
        byte[] fingerprintBytes = Base64.getDecoder().decode(fingerprint);
        try {
            if (encryptionBytes.length != 32 || fingerprintBytes.length != 32
                    || MessageDigest.isEqual(encryptionBytes, fingerprintBytes)) {
                throw new IllegalArgumentException("Two independent 256-bit push keys are required");
            }
            encryptionKey = new SecretKeySpec(encryptionBytes, "AES");
            fingerprintKey = new SecretKeySpec(fingerprintBytes, "HmacSHA256");
        } finally {
            Arrays.fill(encryptionBytes, (byte) 0);
            Arrays.fill(fingerprintBytes, (byte) 0);
        }
    }

    public byte[] fingerprint(String token) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(fingerprintKey);
            return mac.doFinal(token.getBytes(StandardCharsets.UTF_8));
        } catch (GeneralSecurityException failure) {
            throw new IllegalStateException("Push token fingerprint failed");
        }
    }

    public byte[] encrypt(String token, UUID session, UUID generation) {
        byte[] nonce = new byte[NONCE_BYTES];
        random.nextBytes(nonce);
        byte[] ciphertext = transform(Cipher.ENCRYPT_MODE, token.getBytes(StandardCharsets.UTF_8), nonce, session, generation);
        return ByteBuffer.allocate(nonce.length + ciphertext.length).put(nonce).put(ciphertext).array();
    }

    public String decrypt(byte[] ciphertext, short version, UUID session, UUID generation) {
        if (version != KEY_VERSION || ciphertext.length < NONCE_BYTES + 17) {
            throw new IllegalArgumentException("Unsupported push token ciphertext");
        }
        byte[] nonce = Arrays.copyOf(ciphertext, NONCE_BYTES);
        byte[] encrypted = Arrays.copyOfRange(ciphertext, NONCE_BYTES, ciphertext.length);
        return new String(transform(Cipher.DECRYPT_MODE, encrypted, nonce, session, generation), StandardCharsets.UTF_8);
    }

    private byte[] transform(int mode, byte[] bytes, byte[] nonce, UUID session, UUID generation) {
        try {
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(mode, encryptionKey, new GCMParameterSpec(128, nonce));
            cipher.updateAAD((session + ":" + generation + ":" + KEY_VERSION).getBytes(StandardCharsets.UTF_8));
            return cipher.doFinal(bytes);
        } catch (GeneralSecurityException failure) {
            throw new IllegalStateException("Push token encryption or authentication failed");
        }
    }
}
