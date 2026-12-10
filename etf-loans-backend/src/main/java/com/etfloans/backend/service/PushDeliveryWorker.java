package com.etfloans.backend.service;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.time.LocalDateTime;
import java.util.Optional;
import java.util.UUID;

public class PushDeliveryWorker {
    private static final Logger log = LoggerFactory.getLogger(PushDeliveryWorker.class);
    private final JdbcClient jdbc;
    private final PushTokenCipher cipher;
    private final FirebasePushDelivery delivery;
    private final int reminderDays;

    public PushDeliveryWorker(JdbcTemplate jdbc, PushTokenCipher cipher, FirebasePushDelivery delivery, int reminderDays) {
        this.jdbc = JdbcClient.create(jdbc);
        this.cipher = cipher;
        this.delivery = delivery;
        this.reminderDays = reminderDays;
    }

    private record Claim(UUID notice, UUID device, UUID generation, int attempts) {}
    private record Registration(byte[] ciphertext, short keyVersion, UUID session) {}

    @Scheduled(fixedDelay = 10_000)
    public void poll() {
        if (cipher == null || TransactionSynchronizationManager.isActualTransactionActive()) return;
        try {
            pruneDevices(LocalDateTime.now());
            if (!delivery.enabled()) return;
            prepare(LocalDateTime.now());
            // Each claim commits before any provider call. A crashed or timed-out claim is discarded.
            for (int count = 0; count < 10; count++) {
                var claim = claim(LocalDateTime.now());
                if (claim.isEmpty()) break;
                send(claim.get());
            }
        } catch (RuntimeException failure) {
            log.warn("Push delivery poll failed");
        }
    }

    @Scheduled(fixedDelay = 600_000)
    public void generateReminders() {
        if (cipher == null || reminderDays < 0 || reminderDays > 7) return;
        try {
            jdbc.sql("select fcm11_generate_emi_reminders(?)").param(reminderDays).query(Integer.class).single();
        } catch (RuntimeException failure) {
            log.warn("EMI reminder generation failed");
        }
    }

    private void pruneDevices(LocalDateTime now) {
        jdbc.sql("""
                delete from borrower_push_devices where id in (
                    select d.id from borrower_push_devices d join user_sessions s using (session_id)
                    join users u on u.id=d.user_id
                    where d.expires_at <= now() or s.revoked_at is not null or s.expires_at <= ? or not u.is_active
                    limit 100 for update of d skip locked)
                """).param(now).update();
    }

    private void prepare(LocalDateTime now) {
        jdbc.sql("""
                update borrower_push_deliveries set state='discarded',lease_until=null,completed_at=now()
                where (notification_id,device_id) in (
                    select q.notification_id,q.device_id from borrower_push_deliveries q
                    join borrower_push_devices d on d.id=q.device_id
                    join borrower_notifications n on n.id=q.notification_id
                    where (q.state='sending' and q.lease_until<=now()) or
                          (q.state='pending' and (n.read_at is not null or n.created_at < now()-interval '6 hours'
                            or d.generation<>q.registration_generation))
                    limit 100 for update of q skip locked)
                and state in ('pending','sending')
                """).update();
        jdbc.sql("""
                insert into borrower_push_deliveries (notification_id,device_id,registration_generation)
                select n.id,d.id,d.generation
                from borrower_notifications n
                join borrower_push_devices d on d.user_id=n.user_id and n.created_at>=d.created_at
                join user_sessions s on s.session_id=d.session_id and s.revoked_at is null and s.expires_at>?
                join users u on u.id=n.user_id and u.is_active
                where n.read_at is null and n.created_at >= now()-interval '6 hours' and d.expires_at>now()
                    and not exists (select from borrower_push_deliveries q where q.notification_id=n.id and q.device_id=d.id)
                order by n.created_at,n.id,d.id
                limit 100 on conflict (notification_id,device_id) do nothing
                """).param(now).update();
    }

    private Optional<Claim> claim(LocalDateTime now) {
        return jdbc.sql("""
                with eligible as (
                    select q.notification_id,q.device_id
                    from borrower_push_deliveries q
                    join borrower_notifications n on n.id=q.notification_id
                    join borrower_push_devices d on d.id=q.device_id and d.user_id=n.user_id
                    join user_sessions s on s.session_id=d.session_id
                    join users u on u.id=d.user_id and u.is_active
                    where q.state='pending' and q.next_attempt_at<=now() and q.attempt_count<3
                      and d.generation=q.registration_generation and n.read_at is null
                      and n.created_at >= now()-interval '6 hours' and d.expires_at>now()
                      and s.revoked_at is null and s.expires_at>?
                    order by q.next_attempt_at,q.notification_id,q.device_id
                    limit 1 for update of q skip locked
                )
                update borrower_push_deliveries q
                set state='sending',attempt_count=q.attempt_count+1,lease_until=now()+interval '2 minutes'
                from eligible where (q.notification_id,q.device_id)=(eligible.notification_id,eligible.device_id)
                returning q.notification_id,q.device_id,q.registration_generation,q.attempt_count
                """).param(now).query((rows, row) -> new Claim(rows.getObject(1, UUID.class),
                rows.getObject(2, UUID.class), rows.getObject(3, UUID.class), rows.getInt(4))).optional();
    }

    private void send(Claim claim) {
        var registration = jdbc.sql("""
                select d.token_ciphertext,d.key_version,d.session_id
                from borrower_push_devices d
                join user_sessions s on s.session_id=d.session_id
                join users u on u.id=d.user_id and u.is_active
                join borrower_push_deliveries q on q.device_id=d.id and q.registration_generation=d.generation
                join borrower_notifications n on n.id=q.notification_id and n.user_id=d.user_id
                where d.id=? and d.generation=? and n.id=? and q.attempt_count=? and q.state='sending'
                    and q.lease_until>now() and n.read_at is null and d.expires_at>now()
                    and s.revoked_at is null and s.expires_at>?
                """).params(claim.device(), claim.generation(), claim.notice(), claim.attempts(), LocalDateTime.now())
                .query((rows, row) -> new Registration(rows.getBytes(1), rows.getShort(2), rows.getObject(3, UUID.class)))
                .optional();
        if (registration.isEmpty()) {
            finish(claim, "discarded", 0);
            return;
        }
        var device = registration.get();
        FirebasePushDelivery.Attempt attempt;
        try {
            var token = cipher.decrypt(device.ciphertext(), device.keyVersion(), device.session(), claim.generation());
            attempt = delivery.sendInboxAlert(token);
        } catch (RuntimeException failure) {
            log.warn("Push token could not be delivered");
            finish(claim, "discarded", 0);
            return;
        }
        switch (attempt.result()) {
            case ACCEPTED -> finish(claim, "accepted", 0);
            case UNREGISTERED -> jdbc.sql("delete from borrower_push_devices where id=? and generation=?")
                    .params(claim.device(), claim.generation()).update();
            case RETRYABLE -> {
                long delay = Math.max(60L * claim.attempts(), attempt.retryAfterSeconds());
                if (claim.attempts() < 3 && delay <= 3600) finish(claim, "pending", delay);
                else finish(claim, "discarded", 0);
            }
            default -> finish(claim, "discarded", 0);
        }
    }

    private void finish(Claim claim, String state, long delay) {
        jdbc.sql("""
                update borrower_push_deliveries set state=:state,lease_until=null,
                    completed_at=case when :state='pending' then null else now() end,
                    next_attempt_at=now()+(:delay * interval '1 second')
                where notification_id=:notice and device_id=:device and registration_generation=:generation
                    and attempt_count=:attempts and state='sending'
                """).param("state", state).param("delay", delay).param("notice", claim.notice())
                .param("device", claim.device()).param("generation", claim.generation()).param("attempts", claim.attempts())
                .update();
    }
}
