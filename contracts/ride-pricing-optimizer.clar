;; title: ride-pricing-optimizer
;; version: 1.0.0
;; summary: Optimize ride pricing for driver earnings and rider affordability
;; description: Calculate transparent fees, distribute cooperative profits, track driver satisfaction, and maintain competitive pricing

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_INVALID_PARAMETERS (err u201))
(define-constant ERR_RIDE_NOT_FOUND (err u202))
(define-constant ERR_INSUFFICIENT_BALANCE (err u203))
(define-constant ERR_DRIVER_NOT_FOUND (err u204))
(define-constant ERR_PRICING_ZONE_NOT_FOUND (err u205))
(define-constant ERR_INVALID_DISTANCE (err u206))
(define-constant BASE_FARE u200) ;; 2 STX base fare
(define-constant PLATFORM_FEE_PERCENTAGE u10) ;; 10% platform fee (vs 25-30% traditional)
(define-constant MIN_FARE u150) ;; 1.5 STX minimum fare
(define-constant MAX_SURGE_MULTIPLIER u300) ;; 3x maximum surge pricing
(define-constant DISTANCE_RATE u50) ;; 0.5 STX per unit distance
(define-constant TIME_RATE u25) ;; 0.25 STX per minute

;; data vars
(define-data-var total-rides uint u0)
(define-data-var total-revenue uint u0)
(define-data-var cooperative-balance uint u0)
(define-data-var average-satisfaction uint u500) ;; out of 1000

;; data maps
(define-map pricing-zones
  (string-ascii 50) ;; zone name
  {
    base-multiplier: uint,
    surge-multiplier: uint,
    demand-level: uint,
    active-drivers: uint,
    last-updated: uint
  }
)

(define-map rides
  uint ;; ride-id
  {
    driver: principal,
    rider: principal,
    pickup-zone: (string-ascii 50),
    destination-zone: (string-ascii 50),
    distance: uint,
    duration: uint,
    base-fare: uint,
    surge-multiplier: uint,
    total-fare: uint,
    driver-earnings: uint,
    platform-fee: uint,
    timestamp: uint,
    status: (string-ascii 20),
    rider-rating: uint,
    driver-rating: uint
  }
)

(define-map driver-stats
  principal
  {
    total-rides: uint,
    total-earnings: uint,
    average-rating: uint,
    satisfaction-score: uint,
    active-hours: uint,
    efficiency-bonus: uint,
    cooperative-share: uint
  }
)

(define-map demand-tracking
  { zone: (string-ascii 50), hour: uint }
  {
    ride-requests: uint,
    available-drivers: uint,
    average-wait-time: uint,
    surge-history: uint
  }
)

(define-map profit-pools
  uint ;; distribution-period
  {
    total-profit: uint,
    driver-pool: uint,
    cooperative-pool: uint,
    distributed: bool,
    distribution-date: uint
  }
)

;; public functions

;; Calculate ride pricing based on multiple factors
(define-public (calculate-ride-price 
  (pickup-zone (string-ascii 50))
  (destination-zone (string-ascii 50))
  (distance uint)
  (duration uint))
  (let (
    (zone-data (default-to 
      { base-multiplier: u100, surge-multiplier: u100, demand-level: u1, active-drivers: u1, last-updated: u0 }
      (map-get? pricing-zones pickup-zone)
    ))
    (base-price (+ BASE_FARE (* distance DISTANCE_RATE) (* duration TIME_RATE)))
    (zone-adjusted-price (/ (* base-price (get base-multiplier zone-data)) u100))
    (surge-adjusted-price (/ (* zone-adjusted-price (get surge-multiplier zone-data)) u100))
    (final-price (if (< surge-adjusted-price MIN_FARE) MIN_FARE surge-adjusted-price))
    (platform-fee (/ (* final-price PLATFORM_FEE_PERCENTAGE) u100))
    (driver-earnings (- final-price platform-fee))
  )
    (asserts! (> distance u0) ERR_INVALID_DISTANCE)
    (asserts! (> duration u0) ERR_INVALID_PARAMETERS)
    (ok {
      base-fare: base-price,
      surge-multiplier: (get surge-multiplier zone-data),
      total-fare: final-price,
      driver-earnings: driver-earnings,
      platform-fee: platform-fee,
      pricing-zone: pickup-zone
    })
  )
)

;; Record completed ride and update statistics
(define-public (record-ride 
  (ride-id uint)
  (driver principal)
  (rider principal)
  (pickup-zone (string-ascii 50))
  (destination-zone (string-ascii 50))
  (distance uint)
  (duration uint)
  (total-fare uint)
  (driver-rating uint)
  (rider-rating uint))
  (let (
    (platform-fee (/ (* total-fare PLATFORM_FEE_PERCENTAGE) u100))
    (driver-earnings (- total-fare platform-fee))
    (current-driver-stats (default-to 
      { total-rides: u0, total-earnings: u0, average-rating: u500, satisfaction-score: u500, active-hours: u0, efficiency-bonus: u0, cooperative-share: u0 }
      (map-get? driver-stats driver)
    ))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> total-fare u0) ERR_INVALID_PARAMETERS)
    (asserts! (<= driver-rating u1000) ERR_INVALID_PARAMETERS)
    (asserts! (<= rider-rating u1000) ERR_INVALID_PARAMETERS)
    
    ;; Record ride details
    (map-set rides ride-id {
      driver: driver,
      rider: rider,
      pickup-zone: pickup-zone,
      destination-zone: destination-zone,
      distance: distance,
      duration: duration,
      base-fare: (- total-fare platform-fee),
      surge-multiplier: u100,
      total-fare: total-fare,
      driver-earnings: driver-earnings,
      platform-fee: platform-fee,
      timestamp: stacks-block-height,
      status: "completed",
      rider-rating: rider-rating,
      driver-rating: driver-rating
    })
    
    ;; Update driver statistics
    (let (
      (new-ride-count (+ (get total-rides current-driver-stats) u1))
      (new-total-earnings (+ (get total-earnings current-driver-stats) driver-earnings))
      (new-avg-rating (/ (+ (* (get average-rating current-driver-stats) (get total-rides current-driver-stats)) driver-rating) new-ride-count))
    )
      (map-set driver-stats driver (merge current-driver-stats {
        total-rides: new-ride-count,
        total-earnings: new-total-earnings,
        average-rating: new-avg-rating,
        satisfaction-score: (calculate-satisfaction-score driver-rating rider-rating)
      }))
    )
    
    ;; Update global statistics
    (var-set total-rides (+ (var-get total-rides) u1))
    (var-set total-revenue (+ (var-get total-revenue) total-fare))
    (var-set cooperative-balance (+ (var-get cooperative-balance) platform-fee))
    
    (ok true)
  )
)

;; Update pricing zone parameters based on demand
(define-public (update-pricing-zone 
  (zone-name (string-ascii 50))
  (demand-level uint)
  (active-drivers uint))
  (let (
    (surge-multiplier (calculate-surge-multiplier demand-level active-drivers))
    (base-multiplier (if (> active-drivers u5) u90 u110)) ;; Reduce prices when many drivers available
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> demand-level u0) ERR_INVALID_PARAMETERS)
    (asserts! (<= surge-multiplier MAX_SURGE_MULTIPLIER) ERR_INVALID_PARAMETERS)
    
    (map-set pricing-zones zone-name {
      base-multiplier: base-multiplier,
      surge-multiplier: surge-multiplier,
      demand-level: demand-level,
      active-drivers: active-drivers,
      last-updated: stacks-block-height
    })
    (ok true)
  )
)

;; Distribute platform profits to drivers based on performance
(define-public (distribute-platform-profits (distribution-period uint))
  (let (
    (total-profit (var-get cooperative-balance))
    (driver-pool (/ (* total-profit u70) u100)) ;; 70% to drivers
    (cooperative-pool (/ (* total-profit u30) u100)) ;; 30% for platform operations
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> total-profit u0) ERR_INSUFFICIENT_BALANCE)
    
    (map-set profit-pools distribution-period {
      total-profit: total-profit,
      driver-pool: driver-pool,
      cooperative-pool: cooperative-pool,
      distributed: false,
      distribution-date: stacks-block-height
    })
    
    ;; Reset cooperative balance after distribution
    (var-set cooperative-balance u0)
    (ok driver-pool)
  )
)

;; Update driver satisfaction and efficiency metrics
(define-public (update-driver-performance (driver principal) (active-hours uint) (efficiency-score uint))
  (let (
    (current-stats (unwrap! (map-get? driver-stats driver) ERR_DRIVER_NOT_FOUND))
    (efficiency-bonus (if (> efficiency-score u800) u50 u0)) ;; Bonus for high efficiency
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (<= efficiency-score u1000) ERR_INVALID_PARAMETERS)
    
    (map-set driver-stats driver (merge current-stats {
      active-hours: (+ (get active-hours current-stats) active-hours),
      efficiency-bonus: efficiency-bonus,
      satisfaction-score: (/ (+ (get satisfaction-score current-stats) efficiency-score) u2)
    }))
    (ok true)
  )
)

;; read only functions

;; Get current pricing for a zone
(define-read-only (get-zone-pricing (zone-name (string-ascii 50)))
  (map-get? pricing-zones zone-name)
)

;; Get ride information
(define-read-only (get-ride-info (ride-id uint))
  (map-get? rides ride-id)
)

;; Get driver statistics and performance
(define-read-only (get-driver-stats (driver principal))
  (map-get? driver-stats driver)
)

;; Calculate estimated fare for a potential ride
(define-read-only (estimate-fare 
  (pickup-zone (string-ascii 50))
  (distance uint)
  (duration uint))
  (match (map-get? pricing-zones pickup-zone)
    zone-data (let (
      (base-price (+ BASE_FARE (* distance DISTANCE_RATE) (* duration TIME_RATE)))
      (zone-adjusted (/ (* base-price (get base-multiplier zone-data)) u100))
      (surge-adjusted (/ (* zone-adjusted (get surge-multiplier zone-data)) u100))
      (final-price (if (< surge-adjusted MIN_FARE) MIN_FARE surge-adjusted))
      (platform-fee (/ (* final-price PLATFORM_FEE_PERCENTAGE) u100))
    )
      (some {
        estimated-total: final-price,
        driver-earnings: (- final-price platform-fee),
        platform-fee: platform-fee,
        surge-multiplier: (get surge-multiplier zone-data)
      })
    )
    none
  )
)

;; Get platform performance metrics
(define-read-only (get-platform-metrics)
  {
    total-rides: (var-get total-rides),
    total-revenue: (var-get total-revenue),
    cooperative-balance: (var-get cooperative-balance),
    average-satisfaction: (var-get average-satisfaction),
    platform-fee-percentage: PLATFORM_FEE_PERCENTAGE
  }
)

;; Get demand information for planning
(define-read-only (get-demand-info (zone (string-ascii 50)) (hour uint))
  (map-get? demand-tracking { zone: zone, hour: hour })
)

;; Check driver earnings potential in a zone
(define-read-only (get-earnings-potential (zone-name (string-ascii 50)) (estimated-rides uint))
  (match (map-get? pricing-zones zone-name)
    zone-data (let (
      (avg-fare (+ BASE_FARE u300)) ;; Average estimated fare
      (surge-adjusted-fare (/ (* avg-fare (get surge-multiplier zone-data)) u100))
      (platform-fee (/ (* surge-adjusted-fare PLATFORM_FEE_PERCENTAGE) u100))
      (driver-earnings-per-ride (- surge-adjusted-fare platform-fee))
    )
      (some {
        potential-daily-earnings: (* driver-earnings-per-ride estimated-rides),
        average-fare-per-ride: driver-earnings-per-ride,
        current-surge: (get surge-multiplier zone-data),
        demand-level: (get demand-level zone-data)
      })
    )
    none
  )
)

;; private functions

;; Calculate surge multiplier based on supply and demand
(define-private (calculate-surge-multiplier (demand uint) (supply uint))
  (let (
    (demand-supply-ratio (if (> supply u0) (/ (* demand u100) supply) u300))
  )
    (if (< demand-supply-ratio u80)
      u100  ;; No surge
      (if (< demand-supply-ratio u150)
        u125  ;; 25% surge
        (if (< demand-supply-ratio u200)
          u150  ;; 50% surge
          (if (< demand-supply-ratio u250)
            u200  ;; 100% surge
            u300  ;; Maximum 200% surge
          )
        )
      )
    )
  )
)

;; Calculate driver satisfaction score
(define-private (calculate-satisfaction-score (driver-rating uint) (rider-rating uint))
  (let (
    (combined-rating (/ (+ driver-rating rider-rating) u2))
    (satisfaction-bonus (if (> combined-rating u800) u50 u0))
  )
    (+ combined-rating satisfaction-bonus)
  )
)
