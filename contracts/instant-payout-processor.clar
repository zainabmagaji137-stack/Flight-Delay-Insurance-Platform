;; Instant Payout Processor Contract
;; Manages policy purchases and premium collection
;; Executes automatic transfers when conditions are satisfied
;; Maintains audit trail of all transactions

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_POLICY_NOT_FOUND (err u404))
(define-constant ERR_INSUFFICIENT_FUNDS (err u402))
(define-constant ERR_INVALID_AMOUNT (err u400))
(define-constant ERR_POLICY_EXPIRED (err u410))
(define-constant ERR_ALREADY_PAID (err u409))
(define-constant ERR_FLIGHT_NOT_DELAYED (err u406))
(define-constant ERR_WEATHER_NOT_COVERED (err u407))

;; Policy Status Codes
(define-constant POLICY_ACTIVE u1)
(define-constant POLICY_CLAIMED u2)
(define-constant POLICY_EXPIRED u3)
(define-constant POLICY_CANCELLED u4)

;; Payout Tiers (in micro-STX)
(define-constant PAYOUT_TIER_1 u1000000)  ;; 1 STX for 2-4 hours delay
(define-constant PAYOUT_TIER_2 u2000000)  ;; 2 STX for 4-8 hours delay
(define-constant PAYOUT_TIER_3 u5000000)  ;; 5 STX for 8+ hours delay
(define-constant PAYOUT_TIER_4 u10000000) ;; 10 STX for cancellations

;; Coverage Parameters
(define-constant MIN_DELAY_MINUTES u120)     ;; 2 hours minimum delay
(define-constant WEATHER_THRESHOLD u50)      ;; 50% weather probability threshold
(define-constant POLICY_DURATION_BLOCKS u144) ;; ~24 hours in blocks

;; Data Types
(define-map insurance-policies 
    { policy-id: (string-ascii 20) }
    {
        customer: principal,
        flight-number: (string-ascii 10),
        departure-date: uint,
        premium-paid: uint,
        coverage-amount: uint,
        policy-type: (string-ascii 15),
        weather-covered: bool,
        status: uint,
        purchase-block: uint,
        expiry-block: uint,
        payout-amount: uint,
        claim-block: (optional uint)
    }
)

(define-map customer-policies 
    { customer: principal }
    { policy-ids: (list 50 (string-ascii 20)), total-policies: uint }
)

(define-map payout-claims 
    { claim-id: (string-ascii 25) }
    {
        policy-id: (string-ascii 20),
        customer: principal,
        flight-number: (string-ascii 10),
        delay-minutes: uint,
        weather-related: bool,
        payout-amount: uint,
        claim-timestamp: uint,
        processed-timestamp: uint,
        transaction-id: (optional (string-ascii 30))
    }
)

(define-map authorized-processors principal bool)
(define-map flight-oracle-contract principal bool)
(define-map weather-oracle-contract principal bool)

;; Helper Functions
(define-private (min-uint (a uint) (b uint))
    (if (<= a b) a b)
)

(define-data-var total-policies-sold uint u0)
(define-data-var total-premiums-collected uint u0)
(define-data-var total-payouts-made uint u0)
(define-data-var platform-fee-percentage uint u5) ;; 5% platform fee
(define-data-var contract-balance uint u0)

;; Authorization Functions
(define-public (add-processor (processor principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (ok (map-set authorized-processors processor true))
    )
)

(define-public (set-oracle-contract (oracle-type (string-ascii 10)) (contract-address principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (if (is-eq oracle-type "flight")
            (ok (map-set flight-oracle-contract contract-address true))
            (if (is-eq oracle-type "weather")
                (ok (map-set weather-oracle-contract contract-address true))
                ERR_INVALID_AMOUNT
            )
        )
    )
)

(define-read-only (is-authorized-processor (processor principal))
    (default-to false (map-get? authorized-processors processor))
)

;; Policy Purchase Functions
(define-public (purchase-policy
    (policy-id (string-ascii 20))
    (flight-number (string-ascii 10))
    (departure-date uint)
    (coverage-amount uint)
    (policy-type (string-ascii 15))
    (weather-covered bool)
)
    (let (
        (premium (calculate-premium coverage-amount policy-type weather-covered))
        (expiry-block (+ stacks-block-height POLICY_DURATION_BLOCKS))
    )
        (begin
            (asserts! (> coverage-amount u0) ERR_INVALID_AMOUNT)
            (asserts! (> departure-date stacks-block-height) ERR_POLICY_EXPIRED)
            (try! (stx-transfer? premium tx-sender (as-contract tx-sender)))
            (map-set insurance-policies 
                { policy-id: policy-id }
                {
                    customer: tx-sender,
                    flight-number: flight-number,
                    departure-date: departure-date,
                    premium-paid: premium,
                    coverage-amount: coverage-amount,
                    policy-type: policy-type,
                    weather-covered: weather-covered,
                    status: POLICY_ACTIVE,
                    purchase-block: stacks-block-height,
                    expiry-block: expiry-block,
                    payout-amount: u0,
                    claim-block: none
                }
            )
            (update-customer-policies tx-sender policy-id)
            (var-set total-policies-sold (+ (var-get total-policies-sold) u1))
            (var-set total-premiums-collected (+ (var-get total-premiums-collected) premium))
            (var-set contract-balance (+ (var-get contract-balance) premium))
            (ok policy-id)
        )
    )
)

(define-private (calculate-premium 
    (coverage-amount uint) 
    (policy-type (string-ascii 15)) 
    (weather-covered bool)
)
    (let (
        (base-premium (/ coverage-amount u20)) ;; 5% of coverage as base premium
        (weather-multiplier (if weather-covered u150 u100)) ;; 50% extra for weather coverage
        (type-multiplier (if (is-eq policy-type "comprehensive") u120 u100)) ;; 20% extra for comprehensive
    )
        (/ (* (* base-premium weather-multiplier) type-multiplier) u10000)
    )
)

(define-private (update-customer-policies (customer principal) (policy-id (string-ascii 20)))
    (match (map-get? customer-policies { customer: customer })
        existing-data 
            (begin
                (map-set customer-policies 
                    { customer: customer }
                    {
                        policy-ids: (default-to (list policy-id) (as-max-len? (append (get policy-ids existing-data) policy-id) u50)),
                        total-policies: (+ (get total-policies existing-data) u1)
                    }
                )
                true
            )
        (begin
            (map-set customer-policies 
                { customer: customer }
                { policy-ids: (list policy-id), total-policies: u1 }
            )
            true
        )
    )
)

;; Claim Processing Functions
(define-public (process-automatic-claim
    (claim-id (string-ascii 25))
    (policy-id (string-ascii 20))
    (flight-delay-minutes uint)
    (weather-probability uint)
)
    (let (
        (policy-data (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR_POLICY_NOT_FOUND))
        (payout-amount (calculate-payout-amount flight-delay-minutes (get coverage-amount policy-data)))
        (is-weather-related (>= weather-probability WEATHER_THRESHOLD))
    )
        (begin
            (asserts! (is-authorized-processor tx-sender) ERR_UNAUTHORIZED)
            (asserts! (is-eq (get status policy-data) POLICY_ACTIVE) ERR_ALREADY_PAID)
            (asserts! (>= flight-delay-minutes MIN_DELAY_MINUTES) ERR_FLIGHT_NOT_DELAYED)
            (asserts! (< stacks-block-height (get expiry-block policy-data)) ERR_POLICY_EXPIRED)
            ;; Check weather coverage requirement
            (asserts! (or (not is-weather-related) (get weather-covered policy-data)) ERR_WEATHER_NOT_COVERED)
            
            ;; Process payout
            (try! (as-contract (stx-transfer? payout-amount tx-sender (get customer policy-data))))
            
            ;; Update policy status
            (map-set insurance-policies 
                { policy-id: policy-id }
                (merge policy-data {
                    status: POLICY_CLAIMED,
                    payout-amount: payout-amount,
                    claim-block: (some stacks-block-height)
                })
            )
            
            ;; Record claim
            (map-set payout-claims 
                { claim-id: claim-id }
                {
                    policy-id: policy-id,
                    customer: (get customer policy-data),
                    flight-number: (get flight-number policy-data),
                    delay-minutes: flight-delay-minutes,
                    weather-related: is-weather-related,
                    payout-amount: payout-amount,
                    claim-timestamp: stacks-block-height,
                    processed-timestamp: stacks-block-height,
                    transaction-id: none
                }
            )
            
            ;; Update contract stats
            (var-set total-payouts-made (+ (var-get total-payouts-made) payout-amount))
            (var-set contract-balance (- (var-get contract-balance) payout-amount))
            
            (ok payout-amount)
        )
    )
)

(define-private (calculate-payout-amount (delay-minutes uint) (coverage-amount uint))
    (if (>= delay-minutes u480) ;; 8+ hours
        (min-uint coverage-amount PAYOUT_TIER_3)
        (if (>= delay-minutes u240) ;; 4-8 hours
            (min-uint coverage-amount PAYOUT_TIER_2)
            (if (>= delay-minutes u120) ;; 2-4 hours
                (min-uint coverage-amount PAYOUT_TIER_1)
                u0
            )
        )
    )
)

;; Manual Claim Functions
(define-public (submit-manual-claim (policy-id (string-ascii 20)) (evidence (string-ascii 100)))
    (let (
        (policy-data (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR_POLICY_NOT_FOUND))
    )
        (begin
            (asserts! (is-eq tx-sender (get customer policy-data)) ERR_UNAUTHORIZED)
            (asserts! (is-eq (get status policy-data) POLICY_ACTIVE) ERR_ALREADY_PAID)
            (asserts! (< stacks-block-height (get expiry-block policy-data)) ERR_POLICY_EXPIRED)
            ;; This would trigger manual review process
            (ok true)
        )
    )
)

;; Query Functions
(define-read-only (get-policy (policy-id (string-ascii 20)))
    (map-get? insurance-policies { policy-id: policy-id })
)

(define-read-only (get-customer-policies (customer principal))
    (map-get? customer-policies { customer: customer })
)

(define-read-only (get-claim-details (claim-id (string-ascii 25)))
    (map-get? payout-claims { claim-id: claim-id })
)

(define-read-only (get-policy-eligibility 
    (policy-id (string-ascii 20)) 
    (delay-minutes uint) 
    (weather-probability uint)
)
    (match (map-get? insurance-policies { policy-id: policy-id })
        policy-data 
        {
            eligible: (and 
                (is-eq (get status policy-data) POLICY_ACTIVE)
                (>= delay-minutes MIN_DELAY_MINUTES)
                (< stacks-block-height (get expiry-block policy-data))
                (or (< weather-probability WEATHER_THRESHOLD) (get weather-covered policy-data))
            ),
            payout-amount: (calculate-payout-amount delay-minutes (get coverage-amount policy-data)),
            weather-covered: (get weather-covered policy-data),
            expires-at: (get expiry-block policy-data)
        }
        { eligible: false, payout-amount: u0, weather-covered: false, expires-at: u0 }
    )
)

;; Administrative Functions
(define-public (set-platform-fee (new-fee-percentage uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (<= new-fee-percentage u25) ERR_INVALID_AMOUNT) ;; Max 25% fee
        (ok (var-set platform-fee-percentage new-fee-percentage))
    )
)

(define-public (withdraw-platform-fees (amount uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (asserts! (<= amount (var-get contract-balance)) ERR_INSUFFICIENT_FUNDS)
        (try! (as-contract (stx-transfer? amount tx-sender CONTRACT_OWNER)))
        (var-set contract-balance (- (var-get contract-balance) amount))
        (ok amount)
    )
)

(define-public (emergency-pause-policy (policy-id (string-ascii 20)))
    (let (
        (policy-data (unwrap! (map-get? insurance-policies { policy-id: policy-id }) ERR_POLICY_NOT_FOUND))
    )
        (begin
            (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
            (map-set insurance-policies 
                { policy-id: policy-id }
                (merge policy-data { status: POLICY_CANCELLED })
            )
            (ok true)
        )
    )
)

;; Statistics Functions
(define-read-only (get-contract-stats)
    {
        total-policies: (var-get total-policies-sold),
        total-premiums: (var-get total-premiums-collected),
        total-payouts: (var-get total-payouts-made),
        contract-balance: (var-get contract-balance),
        platform-fee: (var-get platform-fee-percentage)
    }
)

(define-read-only (get-contract-owner)
    CONTRACT_OWNER
)
