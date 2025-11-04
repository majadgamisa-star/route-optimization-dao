;; Route Optimization DAO Core Contract
;; A decentralized system for drivers to propose, vote on, and earn rewards for efficient routes

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-registered (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-invalid-proposal (err u104))
(define-constant err-proposal-not-found (err u105))
(define-constant err-voting-ended (err u106))
(define-constant err-voting-active (err u107))
(define-constant err-already-voted (err u108))
(define-constant err-insufficient-deposit (err u109))
(define-constant err-invalid-parameters (err u110))
(define-constant err-unauthorized (err u111))
(define-constant err-proposal-not-approved (err u112))
(define-constant err-reward-claimed (err u113))

;; Data Variables
(define-data-var proposal-counter uint u0)
(define-data-var min-proposal-deposit uint u1000000)
(define-data-var voting-period-blocks uint u144)
(define-data-var quorum-percentage uint u30)
(define-data-var proposal-reward uint u500000)
(define-data-var voter-reward-percentage uint u10)
(define-data-var treasury-balance uint u0)
(define-data-var total-drivers uint u0)

;; Data Maps
(define-map drivers
  principal
  {
    registered-at: uint,
    reputation-score: uint,
    total-proposals: uint,
    approved-proposals: uint,
    total-votes: uint,
    tokens-staked: uint,
    rewards-earned: uint
  }
)

(define-map route-proposals
  uint
  {
    proposer: principal,
    origin-location: (string-ascii 100),
    destination-location: (string-ascii 100),
    distance-km: uint,
    estimated-time-minutes: uint,
    fuel-efficiency-rating: uint,
    description: (string-utf8 500),
    deposit-amount: uint,
    votes-for: uint,
    votes-against: uint,
    total-voters: uint,
    created-at: uint,
    voting-ends-at: uint,
    status: (string-ascii 20),
    reward-claimed: bool
  }
)

(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  {
    vote-weight: uint,
    vote-direction: bool,
    voted-at: uint
  }
)

(define-map driver-stakes
  principal
  uint
)

;; Read-only functions
(define-read-only (get-driver-info (driver principal))
  (map-get? drivers driver)
)

(define-read-only (get-proposal (proposal-id uint))
  (map-get? route-proposals proposal-id)
)

(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

(define-read-only (get-driver-stake (driver principal))
  (default-to u0 (map-get? driver-stakes driver))
)

(define-read-only (get-treasury-balance)
  (ok (var-get treasury-balance))
)

(define-read-only (get-total-drivers)
  (ok (var-get total-drivers))
)

(define-read-only (get-proposal-counter)
  (ok (var-get proposal-counter))
)

(define-read-only (get-governance-params)
  (ok {
    min-deposit: (var-get min-proposal-deposit),
    voting-period: (var-get voting-period-blocks),
    quorum: (var-get quorum-percentage),
    proposal-reward: (var-get proposal-reward),
    voter-reward-pct: (var-get voter-reward-percentage)
  })
)

(define-read-only (is-driver-registered (driver principal))
  (ok (is-some (map-get? drivers driver)))
)

(define-read-only (calculate-voting-power (driver principal))
  (let
    (
      (driver-data (map-get? drivers driver))
      (stake-amount (get-driver-stake driver))
    )
    (match driver-data
      driver-info
        (ok (+ stake-amount (get reputation-score driver-info)))
      (ok u0)
    )
  )
)

(define-read-only (get-proposal-status (proposal-id uint))
  (let
    (
      (proposal (map-get? route-proposals proposal-id))
    )
    (match proposal
      proposal-data
        (ok (get status proposal-data))
      (err err-proposal-not-found)
    )
  )
)

(define-read-only (calculate-approval-percentage (proposal-id uint))
  (let
    (
      (proposal (map-get? route-proposals proposal-id))
    )
    (match proposal
      proposal-data
        (let
          (
            (total-votes (+ (get votes-for proposal-data) (get votes-against proposal-data)))
          )
          (if (> total-votes u0)
            (ok (/ (* (get votes-for proposal-data) u100) total-votes))
            (ok u0)
          )
        )
      (err err-proposal-not-found)
    )
  )
)

;; Public functions
(define-public (register-driver)
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? drivers caller)) err-already-registered)
    (map-set drivers caller {
      registered-at: stacks-block-height,
      reputation-score: u100,
      total-proposals: u0,
      approved-proposals: u0,
      total-votes: u0,
      tokens-staked: u0,
      rewards-earned: u0
    })
    (var-set total-drivers (+ (var-get total-drivers) u1))
    (ok true)
  )
)

(define-public (stake-tokens (amount uint))
  (let
    (
      (caller tx-sender)
      (current-stake (get-driver-stake caller))
      (driver-data (unwrap! (map-get? drivers caller) err-not-registered))
    )
    (asserts! (> amount u0) err-invalid-parameters)
    (map-set driver-stakes caller (+ current-stake amount))
    (map-set drivers caller (merge driver-data { tokens-staked: (+ current-stake amount) }))
    (ok true)
  )
)

(define-public (unstake-tokens (amount uint))
  (let
    (
      (caller tx-sender)
      (current-stake (get-driver-stake caller))
      (driver-data (unwrap! (map-get? drivers caller) err-not-registered))
    )
    (asserts! (>= current-stake amount) err-insufficient-balance)
    (map-set driver-stakes caller (- current-stake amount))
    (map-set drivers caller (merge driver-data { tokens-staked: (- current-stake amount) }))
    (ok true)
  )
)

(define-public (submit-route-proposal
    (origin (string-ascii 100))
    (destination (string-ascii 100))
    (distance uint)
    (time-minutes uint)
    (fuel-rating uint)
    (description (string-utf8 500))
    (deposit uint)
  )
  (let
    (
      (caller tx-sender)
      (driver-data (unwrap! (map-get? drivers caller) err-not-registered))
      (new-proposal-id (+ (var-get proposal-counter) u1))
      (voting-end (+ stacks-block-height (var-get voting-period-blocks)))
    )
    (asserts! (>= deposit (var-get min-proposal-deposit)) err-insufficient-deposit)
    (asserts! (and (> distance u0) (> time-minutes u0)) err-invalid-parameters)
    (asserts! (and (>= fuel-rating u1) (<= fuel-rating u10)) err-invalid-parameters)
    
    (map-set route-proposals new-proposal-id {
      proposer: caller,
      origin-location: origin,
      destination-location: destination,
      distance-km: distance,
      estimated-time-minutes: time-minutes,
      fuel-efficiency-rating: fuel-rating,
      description: description,
      deposit-amount: deposit,
      votes-for: u0,
      votes-against: u0,
      total-voters: u0,
      created-at: stacks-block-height,
      voting-ends-at: voting-end,
      status: "active",
      reward-claimed: false
    })
    
    (map-set drivers caller (merge driver-data { total-proposals: (+ (get total-proposals driver-data) u1) }))
    (var-set proposal-counter new-proposal-id)
    (ok new-proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (support bool) (weight uint))
  (let
    (
      (caller tx-sender)
      (driver-data (unwrap! (map-get? drivers caller) err-not-registered))
      (proposal (unwrap! (map-get? route-proposals proposal-id) err-proposal-not-found))
      (voting-power (unwrap! (calculate-voting-power caller) err-not-registered))
      (actual-weight (if (<= weight voting-power) weight voting-power))
    )
    (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: caller })) err-already-voted)
    (asserts! (is-eq (get status proposal) "active") err-voting-ended)
    (asserts! (<= stacks-block-height (get voting-ends-at proposal)) err-voting-ended)
    (asserts! (> actual-weight u0) err-invalid-parameters)
    
    (map-set proposal-votes
      { proposal-id: proposal-id, voter: caller }
      {
        vote-weight: actual-weight,
        vote-direction: support,
        voted-at: stacks-block-height
      }
    )
    
    (if support
      (map-set route-proposals proposal-id
        (merge proposal {
          votes-for: (+ (get votes-for proposal) actual-weight),
          total-voters: (+ (get total-voters proposal) u1)
        })
      )
      (map-set route-proposals proposal-id
        (merge proposal {
          votes-against: (+ (get votes-against proposal) actual-weight),
          total-voters: (+ (get total-voters proposal) u1)
        })
      )
    )
    
    (map-set drivers caller (merge driver-data { total-votes: (+ (get total-votes driver-data) u1) }))
    (ok true)
  )
)

(define-public (finalize-proposal (proposal-id uint))
  (let
    (
      (proposal (unwrap! (map-get? route-proposals proposal-id) err-proposal-not-found))
      (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
      (approval-percentage (if (> total-votes u0)
                              (/ (* (get votes-for proposal) u100) total-votes)
                              u0))
      (quorum-met (>= (get total-voters proposal) (/ (var-get total-drivers) u10)))
      (approved (and quorum-met (>= approval-percentage (var-get quorum-percentage))))
    )
    (asserts! (is-eq (get status proposal) "active") err-voting-ended)
    (asserts! (> stacks-block-height (get voting-ends-at proposal)) err-voting-active)
    
    (if approved
      (begin
        (map-set route-proposals proposal-id (merge proposal { status: "approved" }))
        (let
          (
            (proposer-data (unwrap! (map-get? drivers (get proposer proposal)) err-not-registered))
          )
          (map-set drivers (get proposer proposal)
            (merge proposer-data {
              approved-proposals: (+ (get approved-proposals proposer-data) u1),
              reputation-score: (+ (get reputation-score proposer-data) u50)
            })
          )
        )
        (ok "approved")
      )
      (begin
        (map-set route-proposals proposal-id (merge proposal { status: "rejected" }))
        (ok "rejected")
      )
    )
  )
)

(define-public (claim-proposal-reward (proposal-id uint))
  (let
    (
      (caller tx-sender)
      (proposal (unwrap! (map-get? route-proposals proposal-id) err-proposal-not-found))
      (driver-data (unwrap! (map-get? drivers caller) err-not-registered))
      (reward-amount (var-get proposal-reward))
    )
    (asserts! (is-eq (get proposer proposal) caller) err-unauthorized)
    (asserts! (is-eq (get status proposal) "approved") err-proposal-not-approved)
    (asserts! (not (get reward-claimed proposal)) err-reward-claimed)
    (asserts! (>= (var-get treasury-balance) reward-amount) err-insufficient-balance)
    
    (map-set route-proposals proposal-id (merge proposal { reward-claimed: true }))
    (map-set drivers caller (merge driver-data { rewards-earned: (+ (get rewards-earned driver-data) reward-amount) }))
    (var-set treasury-balance (- (var-get treasury-balance) reward-amount))
    (ok reward-amount)
  )
)

(define-public (claim-voter-reward (proposal-id uint))
  (let
    (
      (caller tx-sender)
      (proposal (unwrap! (map-get? route-proposals proposal-id) err-proposal-not-found))
      (vote-data (unwrap! (map-get? proposal-votes { proposal-id: proposal-id, voter: caller }) err-not-registered))
      (driver-data (unwrap! (map-get? drivers caller) err-not-registered))
      (base-reward (var-get proposal-reward))
      (voter-reward (/ (* base-reward (var-get voter-reward-percentage)) u100))
    )
    (asserts! (is-eq (get status proposal) "approved") err-proposal-not-approved)
    (asserts! (is-eq (get vote-direction vote-data) true) err-unauthorized)
    (asserts! (>= (var-get treasury-balance) voter-reward) err-insufficient-balance)
    
    (map-set drivers caller (merge driver-data { rewards-earned: (+ (get rewards-earned driver-data) voter-reward) }))
    (var-set treasury-balance (- (var-get treasury-balance) voter-reward))
    (ok voter-reward)
  )
)

(define-public (fund-treasury (amount uint))
  (let
    (
      (current-balance (var-get treasury-balance))
    )
    (asserts! (> amount u0) err-invalid-parameters)
    (var-set treasury-balance (+ current-balance amount))
    (ok true)
  )
)

;; Administrative functions
(define-public (update-min-deposit (new-amount uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-amount u0) err-invalid-parameters)
    (var-set min-proposal-deposit new-amount)
    (ok true)
  )
)

(define-public (update-voting-period (new-period uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-period u0) err-invalid-parameters)
    (var-set voting-period-blocks new-period)
    (ok true)
  )
)

(define-public (update-quorum (new-quorum uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (> new-quorum u0) (<= new-quorum u100)) err-invalid-parameters)
    (var-set quorum-percentage new-quorum)
    (ok true)
  )
)

(define-public (update-proposal-reward (new-reward uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-reward u0) err-invalid-parameters)
    (var-set proposal-reward new-reward)
    (ok true)
  )
)

(define-public (update-voter-reward-percentage (new-percentage uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (and (> new-percentage u0) (<= new-percentage u100)) err-invalid-parameters)
    (var-set voter-reward-percentage new-percentage)
    (ok true)
  )
)

;; title: route-optimization-core
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;

