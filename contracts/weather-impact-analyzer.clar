;; Weather Impact Analyzer Contract
;; Analyzes weather conditions to determine delay causation
;; Provides causation analysis for insurance claim validation

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_WEATHER_NOT_FOUND (err u404))
(define-constant ERR_INVALID_COORDINATES (err u400))
(define-constant ERR_INVALID_WEATHER_TYPE (err u403))

;; Weather Event Types
(define-constant WEATHER_CLEAR u1)
(define-constant WEATHER_RAIN u2)
(define-constant WEATHER_SNOW u3)
(define-constant WEATHER_FOG u4)
(define-constant WEATHER_THUNDERSTORM u5)
(define-constant WEATHER_HURRICANE u6)
(define-constant WEATHER_ICE u7)
(define-constant WEATHER_WIND u8)

;; Impact Severity Levels
(define-constant IMPACT_NONE u0)
(define-constant IMPACT_LOW u1)
(define-constant IMPACT_MODERATE u2)
(define-constant IMPACT_HIGH u3)
(define-constant IMPACT_SEVERE u4)

;; Data Types
(define-map weather-stations 
    { station-id: (string-ascii 20) }
    {
        airport-code: (string-ascii 4),
        latitude: int,
        longitude: int,
        elevation: uint,
        is-active: bool,
        last-updated: uint
    }
)

(define-map weather-reports 
    { report-id: (string-ascii 30) }
    {
        station-id: (string-ascii 20),
        timestamp: uint,
        weather-type: uint,
        temperature: int,
        humidity: uint,
        pressure: uint,
        wind-speed: uint,
        wind-direction: uint,
        visibility: uint,
        precipitation: uint,
        cloud-coverage: uint
    }
)

(define-map weather-impacts 
    { airport-code: (string-ascii 4), timestamp: uint }
    {
        weather-type: uint,
        impact-level: uint,
        delay-probability: uint,
        affected-operations: (list 10 (string-ascii 15)),
        duration-estimate: uint,
        confidence-score: uint,
        analysis-timestamp: uint
    }
)

(define-map authorized-weather-oracles principal bool)
(define-map weather-thresholds 
    { weather-type: uint }
    {
        wind-speed-limit: uint,
        visibility-minimum: uint,
        precipitation-threshold: uint,
        temperature-range-min: int,
        temperature-range-max: int
    }
)

(define-data-var total-weather-reports uint u0)
(define-data-var analysis-fee uint u500)

;; Authorization Functions
(define-public (add-weather-oracle (oracle principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (ok (map-set authorized-weather-oracles oracle true))
    )
)

(define-public (remove-weather-oracle (oracle principal))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (ok (map-delete authorized-weather-oracles oracle))
    )
)

(define-read-only (is-authorized-weather-oracle (oracle principal))
    (default-to false (map-get? authorized-weather-oracles oracle))
)

;; Weather Station Management
(define-public (register-weather-station 
    (station-id (string-ascii 20))
    (airport-code (string-ascii 4))
    (latitude int)
    (longitude int)
    (elevation uint)
)
    (begin
        (asserts! (is-authorized-weather-oracle tx-sender) ERR_UNAUTHORIZED)
        (asserts! (and (>= latitude (- 900000)) (<= latitude 900000)) ERR_INVALID_COORDINATES)
        (asserts! (and (>= longitude (- 1800000)) (<= longitude 1800000)) ERR_INVALID_COORDINATES)
        (ok (map-set weather-stations 
            { station-id: station-id }
            {
                airport-code: airport-code,
                latitude: latitude,
                longitude: longitude,
                elevation: elevation,
                is-active: true,
                last-updated: stacks-block-height
            }
        ))
    )
)

;; Weather Report Functions
(define-public (submit-weather-report
    (report-id (string-ascii 30))
    (station-id (string-ascii 20))
    (weather-type uint)
    (temperature int)
    (humidity uint)
    (pressure uint)
    (wind-speed uint)
    (wind-direction uint)
    (visibility uint)
    (precipitation uint)
    (cloud-coverage uint)
)
    (begin
        (asserts! (is-authorized-weather-oracle tx-sender) ERR_UNAUTHORIZED)
        (asserts! (and (>= weather-type WEATHER_CLEAR) (<= weather-type WEATHER_WIND)) ERR_INVALID_WEATHER_TYPE)
        (map-set weather-reports 
            { report-id: report-id }
            {
                station-id: station-id,
                timestamp: stacks-block-height,
                weather-type: weather-type,
                temperature: temperature,
                humidity: humidity,
                pressure: pressure,
                wind-speed: wind-speed,
                wind-direction: wind-direction,
                visibility: visibility,
                precipitation: precipitation,
                cloud-coverage: cloud-coverage
            }
        )
        (var-set total-weather-reports (+ (var-get total-weather-reports) u1))
        (ok true)
    )
)

;; Impact Analysis Functions
(define-public (analyze-weather-impact
    (airport-code (string-ascii 4))
    (weather-type uint)
    (wind-speed uint)
    (visibility uint)
    (precipitation uint)
    (temperature int)
)
    (let (
        (impact-level (calculate-impact-level weather-type wind-speed visibility precipitation temperature))
        (delay-prob (calculate-delay-probability impact-level weather-type))
        (affected-ops (get-affected-operations weather-type impact-level))
        (duration (estimate-duration impact-level weather-type))
    )
        (begin
            (asserts! (is-authorized-weather-oracle tx-sender) ERR_UNAUTHORIZED)
            (map-set weather-impacts 
                { airport-code: airport-code, timestamp: stacks-block-height }
                {
                    weather-type: weather-type,
                    impact-level: impact-level,
                    delay-probability: delay-prob,
                    affected-operations: affected-ops,
                    duration-estimate: duration,
                    confidence-score: u85,
                    analysis-timestamp: stacks-block-height
                }
            )
            (ok impact-level)
        )
    )
)

(define-private (calculate-impact-level 
    (weather-type uint) 
    (wind-speed uint) 
    (visibility uint) 
    (precipitation uint) 
    (temperature int)
)
    (if (or 
        (>= wind-speed u50) 
        (<= visibility u1000) 
        (>= precipitation u10)
        (or (<= temperature (- 40)) (>= temperature 450))
    )
        IMPACT_SEVERE
        (if (or 
            (>= wind-speed u35) 
            (<= visibility u3000) 
            (>= precipitation u5)
        )
            IMPACT_HIGH
            (if (or 
                (>= wind-speed u25) 
                (<= visibility u8000) 
                (>= precipitation u2)
            )
                IMPACT_MODERATE
                (if (or 
                    (>= wind-speed u15) 
                    (<= visibility u16000)
                )
                    IMPACT_LOW
                    IMPACT_NONE
                )
            )
        )
    )
)

(define-private (calculate-delay-probability (impact-level uint) (weather-type uint))
    (if (is-eq impact-level IMPACT_SEVERE) u95
        (if (is-eq impact-level IMPACT_HIGH) u75
            (if (is-eq impact-level IMPACT_MODERATE) u45
                (if (is-eq impact-level IMPACT_LOW) u20
                    u5
                )
            )
        )
    )
)

(define-private (get-affected-operations (weather-type uint) (impact-level uint))
    (if (is-eq weather-type WEATHER_FOG)
        (list "takeoff" "landing" "ground")
        (if (is-eq weather-type WEATHER_THUNDERSTORM)
            (list "takeoff" "landing" "ground" "fueling")
            (if (is-eq weather-type WEATHER_ICE)
                (list "deicing" "ground" "taxiing")
                (if (is-eq weather-type WEATHER_WIND)
                    (list "takeoff" "landing")
                    (list "general")
                )
            )
        )
    )
)

(define-private (estimate-duration (impact-level uint) (weather-type uint))
    (if (is-eq impact-level IMPACT_SEVERE) u240
        (if (is-eq impact-level IMPACT_HIGH) u120
            (if (is-eq impact-level IMPACT_MODERATE) u60
                (if (is-eq impact-level IMPACT_LOW) u30
                    u0
                )
            )
        )
    )
)

;; Query Functions
(define-read-only (get-weather-report (report-id (string-ascii 30)))
    (map-get? weather-reports { report-id: report-id })
)

(define-read-only (get-weather-impact (airport-code (string-ascii 4)) (timestamp uint))
    (map-get? weather-impacts { airport-code: airport-code, timestamp: timestamp })
)

(define-read-only (get-current-conditions (airport-code (string-ascii 4)))
    (map-get? weather-impacts { airport-code: airport-code, timestamp: stacks-block-height })
)

(define-read-only (is-weather-related-delay 
    (airport-code (string-ascii 4)) 
    (timestamp uint) 
    (threshold-probability uint)
)
    (match (map-get? weather-impacts { airport-code: airport-code, timestamp: timestamp })
        impact-data (ok (>= (get delay-probability impact-data) threshold-probability))
        ERR_WEATHER_NOT_FOUND
    )
)

(define-read-only (get-delay-attribution 
    (airport-code (string-ascii 4)) 
    (timestamp uint)
)
    (match (map-get? weather-impacts { airport-code: airport-code, timestamp: timestamp })
        impact-data (ok {
            is-weather-related: (>= (get delay-probability impact-data) u50),
            confidence: (get confidence-score impact-data),
            impact-level: (get impact-level impact-data),
            weather-type: (get weather-type impact-data)
        })
        ERR_WEATHER_NOT_FOUND
    )
)

(define-read-only (get-weather-station (station-id (string-ascii 20)))
    (map-get? weather-stations { station-id: station-id })
)

;; Threshold Management
(define-public (set-weather-threshold 
    (weather-type uint)
    (wind-limit uint)
    (visibility-min uint)
    (precipitation-threshold uint)
    (temp-min int)
    (temp-max int)
)
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (ok (map-set weather-thresholds 
            { weather-type: weather-type }
            {
                wind-speed-limit: wind-limit,
                visibility-minimum: visibility-min,
                precipitation-threshold: precipitation-threshold,
                temperature-range-min: temp-min,
                temperature-range-max: temp-max
            }
        ))
    )
)

;; Administrative Functions
(define-public (set-analysis-fee (new-fee uint))
    (begin
        (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
        (ok (var-set analysis-fee new-fee))
    )
)

(define-read-only (get-analysis-fee)
    (var-get analysis-fee)
)

(define-read-only (get-total-reports)
    (var-get total-weather-reports)
)

(define-read-only (get-contract-owner)
    CONTRACT_OWNER
)
