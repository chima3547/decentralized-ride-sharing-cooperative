;; title: cooperative-governance-system
;; version: 1.0.0
;; summary: Manage democratic governance for ride-sharing cooperative
;; description: Coordinate driver voting on policies, handle profit distribution, manage platform operations, and ensure fair driver treatment

;; constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_MEMBER_NOT_FOUND (err u101))
(define-constant ERR_PROPOSAL_NOT_FOUND (err u102))
(define-constant ERR_ALREADY_VOTED (err u103))
(define-constant ERR_VOTING_ENDED (err u104))
(define-constant ERR_INSUFFICIENT_STAKE (err u105))
(define-constant ERR_PROPOSAL_ACTIVE (err u106))
(define-constant MIN_STAKE_REQUIRED u1000000) ;; 1 STX minimum stake
(define-constant VOTING_PERIOD u1440) ;; 24 hours in blocks
(define-constant QUORUM_PERCENTAGE u25) ;; 25% quorum requirement

;; data vars
(define-data-var total-members uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var total-staked uint u0)

;; data maps
(define-map members
  principal
  {
    stake: uint,
    reputation-score: uint,
    join-block: uint,
    is-active: bool,
    total-rides: uint,
    earnings-share: uint
  }
)

(define-map proposals
  uint
  {
    proposer: principal,
    title: (string-utf8 100),
    description: (string-utf8 500),
    proposal-type: (string-ascii 20),
    votes-for: uint,
    votes-against: uint,
    start-block: uint,
    end-block: uint,
    executed: bool,
    minimum-stake: uint
  }
)

(define-map votes
  { proposal-id: uint, voter: principal }
  { vote: bool, stake-weight: uint }
)

(define-map profit-distribution
  uint ;; block height
  {
    total-profit: uint,
    distributed: bool,
    per-member-share: uint,
    distribution-date: uint
  }
)

;; public functions

;; Join the cooperative as a member
(define-public (join-cooperative (stake-amount uint))
  (begin
    (asserts! (>= stake-amount MIN_STAKE_REQUIRED) ERR_INSUFFICIENT_STAKE)
    (try! (stx-transfer? stake-amount tx-sender (as-contract tx-sender)))
    (map-set members tx-sender {
      stake: stake-amount,
      reputation-score: u100,
      join-block: stacks-block-height,
      is-active: true,
      total-rides: u0,
      earnings-share: u0
    })
    (var-set total-members (+ (var-get total-members) u1))
    (var-set total-staked (+ (var-get total-staked) stake-amount))
    (ok true)
  )
)

;; Create a new governance proposal
(define-public (create-proposal 
  (title (string-utf8 100)) 
  (description (string-utf8 500)) 
  (proposal-type (string-ascii 20))
  (minimum-stake uint))
  (let (
    (proposal-id (+ (var-get proposal-counter) u1))
    (member-data (unwrap! (map-get? members tx-sender) ERR_MEMBER_NOT_FOUND))
  )
    (asserts! (get is-active member-data) ERR_UNAUTHORIZED)
    (asserts! (>= (get stake member-data) minimum-stake) ERR_INSUFFICIENT_STAKE)
    (map-set proposals proposal-id {
      proposer: tx-sender,
      title: title,
      description: description,
      proposal-type: proposal-type,
      votes-for: u0,
      votes-against: u0,
      start-block: stacks-block-height,
      end-block: (+ stacks-block-height VOTING_PERIOD),
      executed: false,
      minimum-stake: minimum-stake
    })
    (var-set proposal-counter proposal-id)
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let (
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
    (member-data (unwrap! (map-get? members tx-sender) ERR_MEMBER_NOT_FOUND))
    (voter-key { proposal-id: proposal-id, voter: tx-sender })
  )
    (asserts! (get is-active member-data) ERR_UNAUTHORIZED)
    (asserts! (is-none (map-get? votes voter-key)) ERR_ALREADY_VOTED)
    (asserts! (<= stacks-block-height (get end-block proposal)) ERR_VOTING_ENDED)
    (asserts! (>= (get stake member-data) (get minimum-stake proposal)) ERR_INSUFFICIENT_STAKE)
    
    (let (
      (stake-weight (get stake member-data))
      (updated-proposal 
        (if vote-for
          (merge proposal { votes-for: (+ (get votes-for proposal) stake-weight) })
          (merge proposal { votes-against: (+ (get votes-against proposal) stake-weight) })
        )
      )
    )
      (map-set proposals proposal-id updated-proposal)
      (map-set votes voter-key { vote: vote-for, stake-weight: stake-weight })
      (ok true)
    )
  )
)

;; Execute approved proposal
(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals proposal-id) ERR_PROPOSAL_NOT_FOUND))
    (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
    (required-quorum (/ (* (var-get total-staked) QUORUM_PERCENTAGE) u100))
  )
    (asserts! (> stacks-block-height (get end-block proposal)) ERR_PROPOSAL_ACTIVE)
    (asserts! (not (get executed proposal)) ERR_UNAUTHORIZED)
    (asserts! (>= total-votes required-quorum) ERR_UNAUTHORIZED)
    (asserts! (> (get votes-for proposal) (get votes-against proposal)) ERR_UNAUTHORIZED)
    
    (map-set proposals proposal-id (merge proposal { executed: true }))
    (ok true)
  )
)

;; Distribute profits to members
(define-public (distribute-profits (total-profit uint))
  (let (
    (current-block stacks-block-height)
    (member-count (var-get total-members))
    (per-member-share (if (> member-count u0) (/ total-profit member-count) u0))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (> total-profit u0) ERR_UNAUTHORIZED)
    
    (map-set profit-distribution current-block {
      total-profit: total-profit,
      distributed: false,
      per-member-share: per-member-share,
      distribution-date: current-block
    })
    (ok per-member-share)
  )
)

;; Update member reputation and earnings
(define-public (update-member-stats (member principal) (rides-completed uint) (earnings uint))
  (let (
    (member-data (unwrap! (map-get? members member) ERR_MEMBER_NOT_FOUND))
    (reputation-bonus (/ rides-completed u10))
  )
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (map-set members member (merge member-data {
      total-rides: (+ (get total-rides member-data) rides-completed),
      earnings-share: (+ (get earnings-share member-data) earnings),
      reputation-score: (+ (get reputation-score member-data) reputation-bonus)
    }))
    (ok true)
  )
)

;; read only functions

;; Get member information
(define-read-only (get-member-info (member principal))
  (map-get? members member)
)

;; Get proposal information
(define-read-only (get-proposal-info (proposal-id uint))
  (map-get? proposals proposal-id)
)

;; Check if member has voting power for proposal
(define-read-only (can-vote (member principal) (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (match (map-get? members member)
      member-data (and 
        (get is-active member-data)
        (<= stacks-block-height (get end-block proposal))
        (>= (get stake member-data) (get minimum-stake proposal))
        (is-none (map-get? votes { proposal-id: proposal-id, voter: member }))
      )
      false
    )
    false
  )
)

;; Get total cooperative stats
(define-read-only (get-cooperative-stats)
  {
    total-members: (var-get total-members),
    total-staked: (var-get total-staked),
    proposal-count: (var-get proposal-counter)
  }
)

;; Get proposal voting results
(define-read-only (get-voting-results (proposal-id uint))
  (match (map-get? proposals proposal-id)
    proposal (some {
      votes-for: (get votes-for proposal),
      votes-against: (get votes-against proposal),
      total-votes: (+ (get votes-for proposal) (get votes-against proposal)),
      quorum-met: (>= (+ (get votes-for proposal) (get votes-against proposal)) 
                     (/ (* (var-get total-staked) QUORUM_PERCENTAGE) u100)),
      proposal-passed: (> (get votes-for proposal) (get votes-against proposal))
    })
    none
  )
)

;; private functions

;; Execute specific proposal actions based on type
(define-private (execute-proposal-action (proposal-id uint) (action-type (string-ascii 20)))
  (if (is-eq action-type "fee-change")
    (ok true) ;; Placeholder for fee change logic
    (if (is-eq action-type "policy-update")
      (ok true) ;; Placeholder for policy update logic
      (if (is-eq action-type "member-action")
        (ok true) ;; Placeholder for member action logic
        (ok true) ;; Default case
      )
    )
  )
)
