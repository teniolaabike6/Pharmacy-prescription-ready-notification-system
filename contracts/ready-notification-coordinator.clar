;; Pharmacy Prescription Ready Notification System
;; A smart contract for sending pickup alerts, confirming readiness, and tracking patient responses

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-invalid-input (err u103))
(define-constant err-unauthorized (err u104))
(define-constant err-not-ready (err u105))
(define-constant err-already-picked-up (err u106))

;; Data Variables
(define-data-var prescription-counter uint u0)
(define-data-var notification-counter uint u0)
(define-data-var total-notifications-sent uint u0)
(define-data-var total-pickups-completed uint u0)

;; Data Maps
(define-map prescriptions
    { prescription-id: uint }
    {
        rx-number: (string-ascii 50),
        patient: principal,
        submitted-block: uint,
        ready: bool,
        ready-block: (optional uint),
        picked-up: bool,
        pickup-block: (optional uint)
    }
)

(define-map notifications
    { notification-id: uint }
    {
        prescription-id: uint,
        sent-block: uint,
        notification-type: (string-ascii 30),
        delivered: bool
    }
)

(define-map patient-responses
    { prescription-id: uint }
    {
        acknowledged: bool,
        ack-block: (optional uint),
        pickup-intention: (optional (string-ascii 100))
    }
)

(define-map wait-time-metrics
    { prescription-id: uint }
    {
        ready-to-notification: uint,
        notification-to-pickup: uint,
        total-wait-time: uint
    }
)

(define-map pharmacy-staff
    { staff: principal }
    {
        name: (string-ascii 100),
        role: (string-ascii 50),
        authorized: bool
    }
)

;; Read-only Functions
(define-read-only (get-prescription (prescription-id uint))
    (ok (map-get? prescriptions { prescription-id: prescription-id }))
)

(define-read-only (get-notification (notification-id uint))
    (ok (map-get? notifications { notification-id: notification-id }))
)

(define-read-only (get-patient-response (prescription-id uint))
    (ok (map-get? patient-responses { prescription-id: prescription-id }))
)

(define-read-only (get-wait-time-metrics (prescription-id uint))
    (ok (map-get? wait-time-metrics { prescription-id: prescription-id }))
)

(define-read-only (get-staff-info (staff principal))
    (ok (map-get? pharmacy-staff { staff: staff }))
)

(define-read-only (get-prescription-counter)
    (ok (var-get prescription-counter))
)

(define-read-only (get-notification-counter)
    (ok (var-get notification-counter))
)

(define-read-only (get-total-notifications)
    (ok (var-get total-notifications-sent))
)

(define-read-only (get-total-pickups)
    (ok (var-get total-pickups-completed))
)

;; Public Functions

;; Register a prescription
(define-public (register-prescription (rx-number (string-ascii 50)) (patient principal))
    (let
        (
            (new-rx-id (+ (var-get prescription-counter) u1))
            (staff-data (unwrap! (map-get? pharmacy-staff { staff: tx-sender }) err-unauthorized))
        )
        (asserts! (get authorized staff-data) err-unauthorized)
        
        (map-set prescriptions
            { prescription-id: new-rx-id }
            {
                rx-number: rx-number,
                patient: patient,
                submitted-block: block-height,
                ready: false,
                ready-block: none,
                picked-up: false,
                pickup-block: none
            }
        )
        
        (map-set patient-responses
            { prescription-id: new-rx-id }
            {
                acknowledged: false,
                ack-block: none,
                pickup-intention: none
            }
        )
        
        (var-set prescription-counter new-rx-id)
        (ok new-rx-id)
    )
)

;; Authorize pharmacy staff
(define-public (authorize-staff (staff principal) (name (string-ascii 100)) (role (string-ascii 50)))
    (begin
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set pharmacy-staff
            { staff: staff }
            {
                name: name,
                role: role,
                authorized: true
            }
        )
        (ok true)
    )
)

;; Mark prescription as ready
(define-public (mark-prescription-ready (prescription-id uint))
    (let
        (
            (rx-data (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) err-not-found))
            (staff-data (unwrap! (map-get? pharmacy-staff { staff: tx-sender }) err-unauthorized))
        )
        (asserts! (get authorized staff-data) err-unauthorized)
        (asserts! (not (get ready rx-data)) err-invalid-input)
        
        (map-set prescriptions
            { prescription-id: prescription-id }
            (merge rx-data {
                ready: true,
                ready-block: (some block-height)
            })
        )
        (ok true)
    )
)

;; Send ready notification
(define-public (send-ready-notification (prescription-id uint) (notif-type (string-ascii 30)))
    (let
        (
            (new-notif-id (+ (var-get notification-counter) u1))
            (rx-data (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) err-not-found))
            (staff-data (unwrap! (map-get? pharmacy-staff { staff: tx-sender }) err-unauthorized))
        )
        (asserts! (get authorized staff-data) err-unauthorized)
        (asserts! (get ready rx-data) err-not-ready)
        (asserts! (not (get picked-up rx-data)) err-already-picked-up)
        
        (map-set notifications
            { notification-id: new-notif-id }
            {
                prescription-id: prescription-id,
                sent-block: block-height,
                notification-type: notif-type,
                delivered: true
            }
        )
        
        (var-set notification-counter new-notif-id)
        (var-set total-notifications-sent (+ (var-get total-notifications-sent) u1))
        (ok new-notif-id)
    )
)

;; Record patient response
(define-public (record-patient-response (prescription-id uint) (intention (string-ascii 100)))
    (let
        (
            (rx-data (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) err-not-found))
            (response-data (unwrap! (map-get? patient-responses { prescription-id: prescription-id }) err-not-found))
        )
        (asserts! (is-eq (get patient rx-data) tx-sender) err-unauthorized)
        (asserts! (get ready rx-data) err-not-ready)
        
        (map-set patient-responses
            { prescription-id: prescription-id }
            (merge response-data {
                acknowledged: true,
                ack-block: (some block-height),
                pickup-intention: (some intention)
            })
        )
        (ok true)
    )
)

;; Confirm pickup
(define-public (confirm-pickup (prescription-id uint))
    (let
        (
            (rx-data (unwrap! (map-get? prescriptions { prescription-id: prescription-id }) err-not-found))
            (staff-data (unwrap! (map-get? pharmacy-staff { staff: tx-sender }) err-unauthorized))
            (ready-blk (unwrap! (get ready-block rx-data) err-not-ready))
            (ready-to-notif u100)
            (notif-to-pickup (if (> block-height ready-blk) (- block-height ready-blk) u0))
        )
        (asserts! (get authorized staff-data) err-unauthorized)
        (asserts! (get ready rx-data) err-not-ready)
        (asserts! (not (get picked-up rx-data)) err-already-picked-up)
        
        (map-set prescriptions
            { prescription-id: prescription-id }
            (merge rx-data {
                picked-up: true,
                pickup-block: (some block-height)
            })
        )
        
        (map-set wait-time-metrics
            { prescription-id: prescription-id }
            {
                ready-to-notification: ready-to-notif,
                notification-to-pickup: notif-to-pickup,
                total-wait-time: (+ ready-to-notif notif-to-pickup)
            }
        )
        
        (var-set total-pickups-completed (+ (var-get total-pickups-completed) u1))
        (ok true)
    )
)

;; Update staff authorization
(define-public (update-staff-authorization (staff principal) (authorized bool))
    (let
        (
            (staff-data (unwrap! (map-get? pharmacy-staff { staff: staff }) err-not-found))
        )
        (asserts! (is-eq tx-sender contract-owner) err-owner-only)
        
        (map-set pharmacy-staff
            { staff: staff }
            (merge staff-data { authorized: authorized })
        )
        (ok true)
    )
)

