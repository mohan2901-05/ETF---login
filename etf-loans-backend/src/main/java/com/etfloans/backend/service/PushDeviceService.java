package com.etfloans.backend.service;

import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.security.MessageDigest;
import java.time.LocalDateTime;
import java.util.UUID;

public class PushDeviceService {
    private final JdbcClient jdbc;
    private final PushTokenCipher cipher;

    public PushDeviceService(JdbcTemplate jdbc, PushTokenCipher cipher) {
        this.jdbc = JdbcClient.create(jdbc);
        this.cipher = cipher;
    }

    private record Binding(UUID generation, byte[] fingerprint) {}

    public UUID generation(UUID owner, UUID session) {
        requireCipher();
        return current(owner, session).generation();
    }

    @Transactional
    public UUID register(UUID owner, UUID session, String token, UUID expectedGeneration) {
        requireCipher();
        if (token == null || token.length() > 4096 || !token.matches("[!-~]+")) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "Invalid push registration");
        }
        lockActiveSession(owner, session);
        var current = current(owner, session);
        byte[] fingerprint = cipher.fingerprint(token);
        boolean sameToken = current.fingerprint() != null && MessageDigest.isEqual(current.fingerprint(), fingerprint);
        if (!sameToken && !java.util.Objects.equals(expectedGeneration, current.generation())) throw conflict();
        UUID generation = sameToken ? current.generation() : UUID.randomUUID();
        byte[] ciphertext = cipher.encrypt(token, session, generation);
        try {
            jdbc.sql("""
                    insert into borrower_push_devices
                        (session_id,user_id,token_fingerprint,token_ciphertext,key_version,generation,created_at,refreshed_at,expires_at)
                    select :session,:owner,:fingerprint,:ciphertext,:version,:generation,t,t,t+interval '30 days'
                    from (select statement_timestamp() t) time
                    on conflict (session_id) do update set
                        token_fingerprint=excluded.token_fingerprint,token_ciphertext=excluded.token_ciphertext,
                        key_version=excluded.key_version,generation=excluded.generation,refreshed_at=excluded.refreshed_at,
                        expires_at=excluded.expires_at
                    """).param("session", session).param("owner", owner).param("fingerprint", fingerprint)
                    .param("ciphertext", ciphertext).param("version", PushTokenCipher.KEY_VERSION)
                    .param("generation", generation).update();
        } catch (DuplicateKeyException failure) {
            throw conflict();
        }
        return generation;
    }

    @Transactional
    public void deregister(UUID owner, UUID session, UUID generation) {
        requireCipher();
        lockActiveSession(owner, session);
        jdbc.sql("delete from borrower_push_devices where user_id=? and session_id=? and generation=?")
                .params(owner, session, generation).update();
    }

    private Binding current(UUID owner, UUID session) {
        return jdbc.sql("select generation,token_fingerprint from borrower_push_devices where user_id=? and session_id=?")
                .params(owner, session)
                .query((result, row) -> new Binding(result.getObject(1, UUID.class), result.getBytes(2)))
                .optional().orElseGet(() -> new Binding(null, null));
    }

    private void lockActiveSession(UUID owner, UUID session) {
        if (jdbc.sql("""
                select s.session_id from user_sessions s join users u on u.id=s.user_id and u.is_active
                where s.user_id=? and s.session_id=? and s.revoked_at is null and s.expires_at>?
                for update of s
                """).params(owner, session, LocalDateTime.now()).query(UUID.class).optional().isEmpty()) {
            throw new ResponseStatusException(HttpStatus.UNAUTHORIZED, "Invalid or expired session");
        }
    }

    private static ResponseStatusException conflict() {
        return new ResponseStatusException(HttpStatus.CONFLICT, "Push registration changed or is already assigned");
    }

    private void requireCipher() {
        if (cipher == null) {
            throw new ResponseStatusException(HttpStatus.SERVICE_UNAVAILABLE, "Push registration is unavailable");
        }
    }
}
