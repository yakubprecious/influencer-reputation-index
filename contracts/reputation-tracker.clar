;; Influencer Reputation Index - Blockchain-Managed Reputation System
;; Measures verified audience engagement to prevent fraud

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-unauthorized (err u103))
(define-constant err-invalid-params (err u104))
(define-constant err-insufficient-funds (err u105))
(define-constant err-campaign-closed (err u106))
(define-constant err-below-threshold (err u107))
(define-constant err-already-participating (err u108))
(define-constant err-not-participant (err u109))
(define-constant err-fraud-detected (err u110))
(define-constant err-rate-limit (err u111))
(define-constant err-inactive-profile (err u112))

;; Engagement type weights
(define-constant weight-view u1)
(define-constant weight-like u3)
(define-constant weight-comment u5)
(define-constant weight-share u10)
(define-constant weight-save u7)

;; System parameters
(define-constant min-reputation-score u0)
(define-constant max-reputation-score u1000)
(define-constant initial-reputation u100)
(define-constant fraud-threshold u50)
(define-constant rate-limit-window u144) ;; ~24 hours in blocks
(define-constant decay-rate u5)
(define-constant verification-bonus u20)

;; Data Variables
(define-data-var total-influencers uint u0)
(define-data-var total-campaigns uint u0)
(define-data-var total-engagements uint u0)
(define-data-var platform-fee-percentage uint u5)
(define-data-var minimum-campaign-budget uint u1000000)

;; Data Maps

;; Influencer profiles
(define-map influencers
  principal
  {
    username: (string-ascii 64),
    platform-id: (string-ascii 128),
    reputation-score: uint,
    total-engagements: uint,
    verified-engagements: uint,
    registration-block: uint,
    last-activity-block: uint,
    is-active: bool,
    fraud-flags: uint,
    total-earnings: uint
  }
)

;; Engagement records
(define-map engagement-events
  uint
  {
    influencer: principal,
    engagement-type: uint,
    engagement-count: uint,
    weight: uint,
    verifier: principal,
    timestamp-block: uint,
    platform-source: (string-ascii 32),
    is-verified: bool,
    score-impact: uint
  }
)

;; Authorized verifiers
(define-map verifiers
  principal
  {
    is-authorized: bool,
    total-verifications: uint,
    accuracy-score: uint,
    authorized-at: uint,
    revoked: bool
  }
)

;; Campaign data
(define-map campaigns
  uint
  {
    creator: principal,
    budget: uint,
    remaining-budget: uint,
    min-reputation: uint,
    duration-blocks: uint,
    start-block: uint,
    end-block: uint,
    total-participants: uint,
    is-active: bool,
    platform-target: (string-ascii 32),
    engagement-target: uint
  }
)

;; Campaign participation
(define-map campaign-participants
  { campaign-id: uint, participant: principal }
  {
    joined-at: uint,
    engagements-delivered: uint,
    earnings: uint,
    milestones-completed: uint,
    is-active: bool
  }
)

;; Reputation history snapshots
(define-map reputation-snapshots
  { influencer: principal, block-height: uint }
  {
    score: uint,
    engagements: uint,
    flags: uint
  }
)

;; Fraud detection tracking
(define-map fraud-reports
  { influencer: principal, report-id: uint }
  {
    reporter: principal,
    reason: (string-ascii 256),
    reported-at: uint,
    investigated: bool,
    resolution: (optional (string-ascii 256))
  }
)

;; Rate limiting
(define-map last-engagement-submission
  { influencer: principal, verifier: principal }
  uint
)

;; Public Functions

;; Register new influencer
(define-public (register-influencer (username (string-ascii 64)) (platform-id (string-ascii 128)))
  (let
    (
      (caller tx-sender)
    )
    (asserts! (is-none (map-get? influencers caller)) err-already-exists)
    (asserts! (> (len username) u0) err-invalid-params)
    (asserts! (> (len platform-id) u0) err-invalid-params)
    
    (map-set influencers caller {
      username: username,
      platform-id: platform-id,
      reputation-score: initial-reputation,
      total-engagements: u0,
      verified-engagements: u0,
      registration-block: stacks-block-height,
      last-activity-block: stacks-block-height,
      is-active: true,
      fraud-flags: u0,
      total-earnings: u0
    })
    
    (map-set reputation-snapshots 
      { influencer: caller, block-height: stacks-block-height }
      {
        score: initial-reputation,
        engagements: u0,
        flags: u0
      }
    )
    
    (var-set total-influencers (+ (var-get total-influencers) u1))
    (ok true)
  )
)

;; Record engagement event (verifiers only)
(define-public (record-engagement 
    (influencer principal) 
    (engagement-type uint) 
    (engagement-count uint)
  )
  (let
    (
      (verifier-data (unwrap! (map-get? verifiers tx-sender) err-unauthorized))
      (influencer-data (unwrap! (map-get? influencers influencer) err-not-found))
      (engagement-id (var-get total-engagements))
      (weight (get-engagement-weight engagement-type))
      (score-delta (calculate-score-impact weight engagement-count))
      (new-score (min-uint (+ (get reputation-score influencer-data) score-delta) max-reputation-score))
      (last-submission (default-to u0 (map-get? last-engagement-submission { influencer: influencer, verifier: tx-sender })))
    )
    (asserts! (get is-authorized verifier-data) err-unauthorized)
    (asserts! (not (get revoked verifier-data)) err-unauthorized)
    (asserts! (get is-active influencer-data) err-inactive-profile)
    (asserts! (> engagement-count u0) err-invalid-params)
    (asserts! (>= stacks-block-height (+ last-submission rate-limit-window)) err-rate-limit)
    
    ;; Check for fraud patterns
    (asserts! (< score-delta fraud-threshold) err-fraud-detected)
    
    ;; Record engagement event
    (map-set engagement-events engagement-id {
      influencer: influencer,
      engagement-type: engagement-type,
      engagement-count: engagement-count,
      weight: weight,
      verifier: tx-sender,
      timestamp-block: stacks-block-height,
      platform-source: "verified",
      is-verified: true,
      score-impact: score-delta
    })
    
    ;; Update influencer profile
    (map-set influencers influencer (merge influencer-data {
      reputation-score: new-score,
      total-engagements: (+ (get total-engagements influencer-data) engagement-count),
      verified-engagements: (+ (get verified-engagements influencer-data) engagement-count),
      last-activity-block: stacks-block-height
    }))
    
    ;; Update verifier stats
    (map-set verifiers tx-sender (merge verifier-data {
      total-verifications: (+ (get total-verifications verifier-data) u1)
    }))
    
    ;; Update rate limiting
    (map-set last-engagement-submission 
      { influencer: influencer, verifier: tx-sender }
      stacks-block-height
    )
    
    (var-set total-engagements (+ engagement-id u1))
    (ok engagement-id)
  )
)

;; Create campaign
(define-public (create-campaign 
    (budget uint) 
    (min-reputation uint) 
    (duration-blocks uint)
    (platform-target (string-ascii 32))
    (engagement-target uint)
  )
  (let
    (
      (campaign-id (var-get total-campaigns))
    )
    (asserts! (>= budget (var-get minimum-campaign-budget)) err-insufficient-funds)
    (asserts! (>= min-reputation min-reputation-score) err-invalid-params)
    (asserts! (<= min-reputation max-reputation-score) err-invalid-params)
    (asserts! (> duration-blocks u0) err-invalid-params)
    (asserts! (> engagement-target u0) err-invalid-params)
    
    ;; Transfer budget to contract (simplified - in production use proper escrow)
    
    (map-set campaigns campaign-id {
      creator: tx-sender,
      budget: budget,
      remaining-budget: budget,
      min-reputation: min-reputation,
      duration-blocks: duration-blocks,
      start-block: stacks-block-height,
      end-block: (+ stacks-block-height duration-blocks),
      total-participants: u0,
      is-active: true,
      platform-target: platform-target,
      engagement-target: engagement-target
    })
    
    (var-set total-campaigns (+ campaign-id u1))
    (ok campaign-id)
  )
)

;; Join campaign
(define-public (join-campaign (campaign-id uint))
  (let
    (
      (campaign-data (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (influencer-data (unwrap! (map-get? influencers tx-sender) err-not-found))
      (participation-key { campaign-id: campaign-id, participant: tx-sender })
    )
    (asserts! (get is-active campaign-data) err-campaign-closed)
    (asserts! (< stacks-block-height (get end-block campaign-data)) err-campaign-closed)
    (asserts! (>= (get reputation-score influencer-data) (get min-reputation campaign-data)) err-below-threshold)
    (asserts! (get is-active influencer-data) err-inactive-profile)
    (asserts! (is-none (map-get? campaign-participants participation-key)) err-already-participating)
    
    (map-set campaign-participants participation-key {
      joined-at: stacks-block-height,
      engagements-delivered: u0,
      earnings: u0,
      milestones-completed: u0,
      is-active: true
    })
    
    (map-set campaigns campaign-id (merge campaign-data {
      total-participants: (+ (get total-participants campaign-data) u1)
    }))
    
    (ok true)
  )
)

;; Submit campaign engagement
(define-public (submit-campaign-engagement 
    (campaign-id uint) 
    (engagement-count uint)
  )
  (let
    (
      (campaign-data (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (participation-key { campaign-id: campaign-id, participant: tx-sender })
      (participation-data (unwrap! (map-get? campaign-participants participation-key) err-not-participant))
      (influencer-data (unwrap! (map-get? influencers tx-sender) err-not-found))
      (payout (calculate-campaign-payout (get remaining-budget campaign-data) engagement-count (get engagement-target campaign-data)))
    )
    (asserts! (get is-active campaign-data) err-campaign-closed)
    (asserts! (get is-active participation-data) err-not-participant)
    (asserts! (> engagement-count u0) err-invalid-params)
    (asserts! (>= (get remaining-budget campaign-data) payout) err-insufficient-funds)
    
    ;; Update participation
    (map-set campaign-participants participation-key (merge participation-data {
      engagements-delivered: (+ (get engagements-delivered participation-data) engagement-count),
      earnings: (+ (get earnings participation-data) payout),
      milestones-completed: (+ (get milestones-completed participation-data) u1)
    }))
    
    ;; Update campaign budget
    (map-set campaigns campaign-id (merge campaign-data {
      remaining-budget: (- (get remaining-budget campaign-data) payout)
    }))
    
    ;; Update influencer earnings
    (map-set influencers tx-sender (merge influencer-data {
      total-earnings: (+ (get total-earnings influencer-data) payout)
    }))
    
    (ok payout)
  )
)

;; Report fraud
(define-public (report-fraud 
    (influencer principal) 
    (reason (string-ascii 256))
  )
  (let
    (
      (influencer-data (unwrap! (map-get? influencers influencer) err-not-found))
      (report-id (get fraud-flags influencer-data))
    )
    (asserts! (> (len reason) u0) err-invalid-params)
    
    (map-set fraud-reports 
      { influencer: influencer, report-id: report-id }
      {
        reporter: tx-sender,
        reason: reason,
        reported-at: stacks-block-height,
        investigated: false,
        resolution: none
      }
    )
    
    (map-set influencers influencer (merge influencer-data {
      fraud-flags: (+ (get fraud-flags influencer-data) u1)
    }))
    
    (ok report-id)
  )
)

;; Admin Functions

;; Authorize verifier
(define-public (authorize-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-none (map-get? verifiers verifier)) err-already-exists)
    
    (map-set verifiers verifier {
      is-authorized: true,
      total-verifications: u0,
      accuracy-score: u100,
      authorized-at: stacks-block-height,
      revoked: false
    })
    
    (ok true)
  )
)

;; Revoke verifier
(define-public (revoke-verifier (verifier principal))
  (let
    (
      (verifier-data (unwrap! (map-get? verifiers verifier) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set verifiers verifier (merge verifier-data {
      revoked: true
    }))
    
    (ok true)
  )
)

;; Deactivate influencer profile
(define-public (deactivate-profile (influencer principal))
  (let
    (
      (influencer-data (unwrap! (map-get? influencers influencer) err-not-found))
    )
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set influencers influencer (merge influencer-data {
      is-active: false
    }))
    
    (ok true)
  )
)

;; Update platform fee
(define-public (update-platform-fee (new-fee uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-fee u20) err-invalid-params)
    (var-set platform-fee-percentage new-fee)
    (ok true)
  )
)

;; Read-only Functions

;; Get influencer profile
(define-read-only (get-influencer-profile (influencer principal))
  (ok (unwrap! (map-get? influencers influencer) err-not-found))
)

;; Get reputation score
(define-read-only (get-reputation-score (influencer principal))
  (ok (get reputation-score (unwrap! (map-get? influencers influencer) err-not-found)))
)

;; Get engagement event
(define-read-only (get-engagement-event (event-id uint))
  (ok (unwrap! (map-get? engagement-events event-id) err-not-found))
)

;; Get campaign details
(define-read-only (get-campaign-details (campaign-id uint))
  (ok (unwrap! (map-get? campaigns campaign-id) err-not-found))
)

;; Get campaign participation
(define-read-only (get-campaign-participation (campaign-id uint) (participant principal))
  (ok (unwrap! (map-get? campaign-participants { campaign-id: campaign-id, participant: participant }) err-not-found))
)

;; Get verifier status
(define-read-only (get-verifier-status (verifier principal))
  (ok (unwrap! (map-get? verifiers verifier) err-not-found))
)

;; Get total statistics
(define-read-only (get-platform-stats)
  (ok {
    total-influencers: (var-get total-influencers),
    total-campaigns: (var-get total-campaigns),
    total-engagements: (var-get total-engagements),
    platform-fee: (var-get platform-fee-percentage)
  })
)

;; Get reputation snapshot
(define-read-only (get-reputation-snapshot (influencer principal) (block uint))
  (ok (unwrap! (map-get? reputation-snapshots { influencer: influencer, block-height: block }) err-not-found))
)

;; Get fraud report
(define-read-only (get-fraud-report (influencer principal) (report-id uint))
  (ok (unwrap! (map-get? fraud-reports { influencer: influencer, report-id: report-id }) err-not-found))
)

;; Check if influencer eligible for campaign
(define-read-only (is-eligible-for-campaign (influencer principal) (campaign-id uint))
  (let
    (
      (campaign-data (unwrap! (map-get? campaigns campaign-id) err-not-found))
      (influencer-data (unwrap! (map-get? influencers influencer) err-not-found))
    )
    (ok (and 
      (get is-active influencer-data)
      (get is-active campaign-data)
      (>= (get reputation-score influencer-data) (get min-reputation campaign-data))
      (< stacks-block-height (get end-block campaign-data))
    ))
  )
)

;; Private Functions

;; Helper function for minimum value
(define-private (min-uint (a uint) (b uint))
  (if (< a b) a b)
)

;; Calculate engagement weight
(define-private (get-engagement-weight (engagement-type uint))
  (if (is-eq engagement-type u1)
    weight-view
    (if (is-eq engagement-type u2)
      weight-like
      (if (is-eq engagement-type u3)
        weight-comment
        (if (is-eq engagement-type u4)
          weight-share
          (if (is-eq engagement-type u5)
            weight-save
            u1
          )
        )
      )
    )
  )
)

;; Calculate score impact
(define-private (calculate-score-impact (weight uint) (count uint))
  (/ (* weight count) u10)
)

;; Calculate campaign payout
(define-private (calculate-campaign-payout (remaining-budget uint) (engagements uint) (target uint))
  (let
    (
      (engagement-ratio (/ (* engagements u100) target))
      (base-payout (/ remaining-budget u10))
    )
    (/ (* base-payout engagement-ratio) u100)
  )
)

;; Calculate reputation decay
(define-private (calculate-decay (current-score uint) (blocks-inactive uint))
  (let
    (
      (decay-amount (/ (* blocks-inactive decay-rate) u1000))
    )
    (if (> decay-amount current-score)
      min-reputation-score
      (- current-score decay-amount)
    )
  )
)


