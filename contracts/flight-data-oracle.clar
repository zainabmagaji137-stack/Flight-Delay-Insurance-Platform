;; Flight Data Oracle Contract
;; Integrates with flight tracking APIs and airline delay notifications
;; Maintains reliable flight status data with redundancy

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_FLIGHT_NOT_FOUND (err u404))
(define-constant ERR_INVALID_STATUS (err u400))
(define-constant ERR_DATA_SOURCE_LIMIT (err u429))

;; Flight Status Codes
(define-constant STATUS_SCHEDULED u1)
(define-constant STATUS_BOARDING u2)
(define-constant STATUS_DEPARTED u3)
(define-constant STATUS_DELAYED u4)
(define-constant STATUS_CANCELLED u5)
(define-constant STATUS_ARRIVED u6)

;; Data Types
(define-map flights 
    { flight-number: (string-ascii 10) }
    {
        airline: (string-ascii 5),
        departure-airport: (string-ascii 4),
        arrival-airport: (string-ascii 4),
        scheduled-departure: uint,
        scheduled-arrival: uint,
        actual-departure: (optional uint),
        actual-arrival: (optional uint),
        status: uint,
        gate: (optional (string-ascii 10)),
        terminal: (optional (string-ascii 5)),
        aircraft-type: (optional (string-ascii 10)),
        delay-minutes: uint,
        last-updated: uint,
        data-source: (string-ascii 20),
        confidence-score: uint
    }
)

(define-map authorized-oracles principal bool)
(define-map data-sources 
    { source-name: (string-ascii 20) }
    {
        is-active: bool,
        reliability-score: uint,
        last-update: uint,
        total-updates: uint
    }
)

(define-data-var total-flights-tracked uint u0)
(define-data-var oracle-fee uint u1000)

;; Authorization Functions
(define-public (add-oracle (oracle principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (ok (map-set authorized-oracles oracle true))
    )
)

(define-public (remove-oracle (oracle principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (ok (map-delete authorized-oracles oracle))
    )
)

(define-read-only (is-authorized-oracle (oracle principal))
    (default-to false (map-get? authorized-oracles oracle))
)

;; Data Source Management
(define-public (register-data-source (source-name (string-ascii 20)))
    (begin
        (asserts! (is-authorized-oracle tx-sender) ERR_UNAUTHORIZED)
        (ok (map-set data-sources 
            { source-name: source-name }
            {
                is-active: true,
                reliability-score: u100,
                last-update: stacks-block-height,
                total-updates: u0
            }
        ))
    )
)

(define-public (update-data-source-reliability (source-name (string-ascii 20)) (score uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (and (>= score u0) (<= score u100)) ERR_INVALID_STATUS)
        (match (map-get? data-sources { source-name: source-name })
            source-data (ok (map-set data-sources 
                { source-name: source-name }
                (merge source-data { reliability-score: score })
            ))
            ERR_FLIGHT_NOT_FOUND
        )
    )
)

;; Flight Data Functions
(define-public (add-flight-data 
    (flight-number (string-ascii 10))
    (airline (string-ascii 5))
    (departure-airport (string-ascii 4))
    (arrival-airport (string-ascii 4))
    (scheduled-departure uint)
    (scheduled-arrival uint)
    (data-source (string-ascii 20))
)
    (begin
        (asserts! (is-authorized-oracle tx-sender) ERR_UNAUTHORIZED)
        (map-set flights 
            { flight-number: flight-number }
            {
                airline: airline,
                departure-airport: departure-airport,
                arrival-airport: arrival-airport,
                scheduled-departure: scheduled-departure,
                scheduled-arrival: scheduled-arrival,
                actual-departure: none,
                actual-arrival: none,
                status: STATUS_SCHEDULED,
                gate: none,
                terminal: none,
                aircraft-type: none,
                delay-minutes: u0,
                last-updated: stacks-block-height,
                data-source: data-source,
                confidence-score: u100
            }
        )
        (var-set total-flights-tracked (+ (var-get total-flights-tracked) u1))
        (ok true)
    )
)

(define-public (update-flight-status
    (flight-number (string-ascii 10))
    (status uint)
    (actual-departure (optional uint))
    (actual-arrival (optional uint))
    (gate (optional (string-ascii 10)))
    (terminal (optional (string-ascii 5)))
    (delay-minutes uint)
    (data-source (string-ascii 20))
)
    (begin
        (asserts! (is-authorized-oracle tx-sender) ERR_UNAUTHORIZED)
        (asserts! (and (>= status STATUS_SCHEDULED) (<= status STATUS_ARRIVED)) ERR_INVALID_STATUS)
        (match (map-get? flights { flight-number: flight-number })
            flight-data (begin
                (map-set flights 
                    { flight-number: flight-number }
                    (merge flight-data {
                        status: status,
                        actual-departure: actual-departure,
                        actual-arrival: actual-arrival,
                        gate: gate,
                        terminal: terminal,
                        delay-minutes: delay-minutes,
                        last-updated: stacks-block-height,
                        data-source: data-source
                    })
                )
                (update-data-source-stats data-source)
                (ok true)
            )
            ERR_FLIGHT_NOT_FOUND
        )
    )
)

(define-private (update-data-source-stats (source-name (string-ascii 20)))
    (match (map-get? data-sources { source-name: source-name })
        source-data (map-set data-sources 
            { source-name: source-name }
            (merge source-data {
                last-update: stacks-block-height,
                total-updates: (+ (get total-updates source-data) u1)
            })
        )
        false
    )
)

;; Query Functions
(define-read-only (get-flight-status (flight-number (string-ascii 10)))
    (map-get? flights { flight-number: flight-number })
)

(define-read-only (get-flight-delay (flight-number (string-ascii 10)))
    (match (map-get? flights { flight-number: flight-number })
        flight-data (ok (get delay-minutes flight-data))
        ERR_FLIGHT_NOT_FOUND
    )
)

(define-read-only (is-flight-delayed (flight-number (string-ascii 10)) (threshold-minutes uint))
    (match (map-get? flights { flight-number: flight-number })
        flight-data (ok (>= (get delay-minutes flight-data) threshold-minutes))
        ERR_FLIGHT_NOT_FOUND
    )
)

(define-read-only (get-departure-info (flight-number (string-ascii 10)))
    (match (map-get? flights { flight-number: flight-number })
        flight-data (ok {
            scheduled: (get scheduled-departure flight-data),
            actual: (get actual-departure flight-data),
            gate: (get gate flight-data),
            terminal: (get terminal flight-data)
        })
        ERR_FLIGHT_NOT_FOUND
    )
)

(define-read-only (get-data-source-info (source-name (string-ascii 20)))
    (map-get? data-sources { source-name: source-name })
)

;; Administrative Functions
(define-public (set-oracle-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (ok (var-set oracle-fee new-fee))
    )
)

(define-read-only (get-oracle-fee)
    (var-get oracle-fee)
)

(define-read-only (get-total-flights)
    (var-get total-flights-tracked)
)

(define-read-only (get-contract-owner)
    CONTRACT_OWNER
)
