;; Digital Warranty Management System
;; Blockchain-based warranty management for consumer electronics and appliances
;; Handles product registration, warranty tracking, and automated claim processing

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u401))
(define-constant ERR_NOT_FOUND (err u404))
(define-constant ERR_ALREADY_EXISTS (err u409))
(define-constant ERR_INVALID_WARRANTY (err u400))
(define-constant ERR_EXPIRED_WARRANTY (err u410))
(define-constant ERR_INVALID_CLAIM (err u402))
(define-constant ERR_CLAIM_ALREADY_PROCESSED (err u411))
(define-constant ERR_INSUFFICIENT_FUNDS (err u403))

;; Warranty status constants
(define-constant WARRANTY_ACTIVE u1)
(define-constant WARRANTY_EXPIRED u2)
(define-constant WARRANTY_VOIDED u3)

;; Claim status constants  
(define-constant CLAIM_PENDING u1)
(define-constant CLAIM_APPROVED u2)
(define-constant CLAIM_REJECTED u3)
(define-constant CLAIM_PROCESSED u4)

;; Data Variables
(define-data-var next-product-id uint u1)
(define-data-var next-claim-id uint u1)
(define-data-var total-manufacturers uint u0)
(define-data-var total-products uint u0)
(define-data-var total-claims uint u0)

;; Data Maps

;; Manufacturers registry
(define-map manufacturers
  { manufacturer-id: principal }
  {
    name: (string-ascii 100),
    verified: bool,
    registration-block: uint,
    active: bool,
    total-products: uint
  }
)

;; Product registry with warranty details
(define-map products
  { product-id: uint }
  {
    manufacturer: principal,
    model: (string-ascii 100),
    serial-number: (string-ascii 50),
    category: (string-ascii 50),
    warranty-months: uint,
    purchase-date: uint,
    customer: principal,
    warranty-status: uint,
    registration-block: uint,
    warranty-expiry: uint
  }
)

;; Warranty claims registry
(define-map warranty-claims
  { claim-id: uint }
  {
    product-id: uint,
    customer: principal,
    manufacturer: principal,
    claim-type: (string-ascii 50),
    description: (string-ascii 500),
    claim-date: uint,
    status: uint,
    approved-by: (optional principal),
    resolution: (optional (string-ascii 500)),
    processing-date: (optional uint)
  }
)

;; Customer product ownership
(define-map customer-products
  { customer: principal, product-id: uint }
  { owned: bool }
)

;; Manufacturer claim statistics
(define-map manufacturer-stats
  { manufacturer: principal }
  {
    total-claims: uint,
    approved-claims: uint,
    rejected-claims: uint,
    pending-claims: uint
  }
)

;; Private Functions

;; Check if warranty is still valid
(define-private (is-warranty-valid (product-id uint))
  (match (map-get? products { product-id: product-id })
    product
    (let ((warranty-expiry (get warranty-expiry product))
          (current-block stacks-block-height))
      (and 
        (is-eq (get warranty-status product) WARRANTY_ACTIVE)
        (< current-block warranty-expiry)))
    false
  )
)

;; Calculate warranty expiry block
(define-private (calculate-warranty-expiry (purchase-date uint) (warranty-months uint))
  ;; Approximate blocks per month (assuming 10 min blocks = 4320 blocks/month)
  (+ purchase-date (* warranty-months u4320))
)

;; Update manufacturer statistics
(define-private (update-manufacturer-stats (manufacturer principal) (status-change uint))
  (let (
    (current-stats (default-to 
      { total-claims: u0, approved-claims: u0, rejected-claims: u0, pending-claims: u0 }
      (map-get? manufacturer-stats { manufacturer: manufacturer })
    ))
  )
    (map-set manufacturer-stats
      { manufacturer: manufacturer }
      (if (is-eq status-change CLAIM_APPROVED)
        (merge current-stats { approved-claims: (+ (get approved-claims current-stats) u1) })
        (if (is-eq status-change CLAIM_REJECTED)
          (merge current-stats { rejected-claims: (+ (get rejected-claims current-stats) u1) })
          (merge current-stats { pending-claims: (+ (get pending-claims current-stats) u1) })
        )
      )
    )
  )
)

;; Public Functions

;; Register a new manufacturer
(define-public (register-manufacturer (name (string-ascii 100)))
  (let ((manufacturer tx-sender))
    (asserts! (is-none (map-get? manufacturers { manufacturer-id: manufacturer })) ERR_ALREADY_EXISTS)
    (asserts! (> (len name) u0) ERR_INVALID_WARRANTY)
    
    (map-set manufacturers
      { manufacturer-id: manufacturer }
      {
        name: name,
        verified: false,
        registration-block: stacks-block-height,
        active: true,
        total-products: u0
      }
    )
    
    (var-set total-manufacturers (+ (var-get total-manufacturers) u1))
    (ok manufacturer)
  )
)

;; Verify a manufacturer (only contract owner)
(define-public (verify-manufacturer (manufacturer principal))
  (begin
    (asserts! (is-eq tx-sender CONTRACT_OWNER) ERR_UNAUTHORIZED)
    (asserts! (is-some (map-get? manufacturers { manufacturer-id: manufacturer })) ERR_NOT_FOUND)
    
    (match (map-get? manufacturers { manufacturer-id: manufacturer })
      current-data
      (begin
        (map-set manufacturers
          { manufacturer-id: manufacturer }
          (merge current-data { verified: true })
        )
        (ok true)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Register a new product
(define-public (register-product 
    (model (string-ascii 100))
    (serial-number (string-ascii 50))
    (category (string-ascii 50))
    (warranty-months uint)
    (customer principal)
  )
  (let (
    (product-id (var-get next-product-id))
    (manufacturer tx-sender)
    (warranty-expiry (calculate-warranty-expiry stacks-block-height warranty-months))
  )
    ;; Validate manufacturer is registered and verified
    (match (map-get? manufacturers { manufacturer-id: manufacturer })
      manufacturer-data
      (begin
        (asserts! (get verified manufacturer-data) ERR_UNAUTHORIZED)
        (asserts! (get active manufacturer-data) ERR_UNAUTHORIZED)
        (asserts! (> warranty-months u0) ERR_INVALID_WARRANTY)
        (asserts! (> (len model) u0) ERR_INVALID_WARRANTY)
        (asserts! (> (len serial-number) u0) ERR_INVALID_WARRANTY)
        
        ;; Register the product
        (map-set products
          { product-id: product-id }
          {
            manufacturer: manufacturer,
            model: model,
            serial-number: serial-number,
            category: category,
            warranty-months: warranty-months,
            purchase-date: stacks-block-height,
            customer: customer,
            warranty-status: WARRANTY_ACTIVE,
            registration-block: stacks-block-height,
            warranty-expiry: warranty-expiry
          }
        )
        
        ;; Set customer ownership
        (map-set customer-products
          { customer: customer, product-id: product-id }
          { owned: true }
        )
        
        ;; Update manufacturer product count
        (map-set manufacturers
          { manufacturer-id: manufacturer }
          (merge manufacturer-data { total-products: (+ (get total-products manufacturer-data) u1) })
        )
        
        ;; Update counters
        (var-set next-product-id (+ product-id u1))
        (var-set total-products (+ (var-get total-products) u1))
        
        (ok product-id)
      )
      ERR_UNAUTHORIZED
    )
  )
)

;; Submit a warranty claim
(define-public (submit-claim
    (product-id uint)
    (claim-type (string-ascii 50))
    (description (string-ascii 500))
  )
  (let (
    (claim-id (var-get next-claim-id))
    (customer tx-sender)
  )
    ;; Validate product exists and customer owns it
    (match (map-get? products { product-id: product-id })
      product-data
      (begin
        (asserts! (is-eq (get customer product-data) customer) ERR_UNAUTHORIZED)
        (asserts! (is-warranty-valid product-id) ERR_EXPIRED_WARRANTY)
        (asserts! (> (len claim-type) u0) ERR_INVALID_CLAIM)
        (asserts! (> (len description) u0) ERR_INVALID_CLAIM)
        
        ;; Create warranty claim
        (map-set warranty-claims
          { claim-id: claim-id }
          {
            product-id: product-id,
            customer: customer,
            manufacturer: (get manufacturer product-data),
            claim-type: claim-type,
            description: description,
            claim-date: stacks-block-height,
            status: CLAIM_PENDING,
            approved-by: none,
            resolution: none,
            processing-date: none
          }
        )
        
        ;; Update statistics
        (update-manufacturer-stats (get manufacturer product-data) CLAIM_PENDING)
        
        ;; Update counters
        (var-set next-claim-id (+ claim-id u1))
        (var-set total-claims (+ (var-get total-claims) u1))
        
        (ok claim-id)
      )
      ERR_NOT_FOUND
    )
  )
)

;; Process warranty claim (manufacturer only)
(define-public (process-claim
    (claim-id uint)
    (approved bool)
    (resolution (string-ascii 500))
  )
  (let ((manufacturer tx-sender))
    (match (map-get? warranty-claims { claim-id: claim-id })
      claim-data
      (begin
        (asserts! (is-eq (get manufacturer claim-data) manufacturer) ERR_UNAUTHORIZED)
        (asserts! (is-eq (get status claim-data) CLAIM_PENDING) ERR_CLAIM_ALREADY_PROCESSED)
        (asserts! (> (len resolution) u0) ERR_INVALID_CLAIM)
        
        (let ((new-status (if approved CLAIM_APPROVED CLAIM_REJECTED)))
          ;; Update claim status
          (map-set warranty-claims
            { claim-id: claim-id }
            (merge claim-data {
              status: new-status,
              approved-by: (some manufacturer),
              resolution: (some resolution),
              processing-date: (some stacks-block-height)
            })
          )
          
          ;; Update manufacturer statistics
          (update-manufacturer-stats manufacturer new-status)
          
          (ok new-status)
        )
      )
      ERR_NOT_FOUND
    )
  )
)

;; Read-only functions

;; Get product details
(define-read-only (get-product (product-id uint))
  (map-get? products { product-id: product-id })
)

;; Get manufacturer details
(define-read-only (get-manufacturer (manufacturer-id principal))
  (map-get? manufacturers { manufacturer-id: manufacturer-id })
)

;; Get claim details
(define-read-only (get-claim (claim-id uint))
  (map-get? warranty-claims { claim-id: claim-id })
)

;; Check warranty status
(define-read-only (check-warranty-status (product-id uint))
  (match (map-get? products { product-id: product-id })
    product
    (let (
      (expiry-block (get warranty-expiry product))
      (current-status (get warranty-status product))
    )
      (ok {
        status: current-status,
        valid: (is-warranty-valid product-id),
        expires-at-block: expiry-block,
        blocks-remaining: (if (> expiry-block stacks-block-height) (- expiry-block stacks-block-height) u0)
      })
    )
    ERR_NOT_FOUND
  )
)

;; Get customer products
(define-read-only (is-product-owner (customer principal) (product-id uint))
  (default-to false (get owned (map-get? customer-products { customer: customer, product-id: product-id })))
)

;; Get manufacturer statistics
(define-read-only (get-manufacturer-stats (manufacturer principal))
  (map-get? manufacturer-stats { manufacturer: manufacturer })
)

;; Get contract statistics
(define-read-only (get-contract-stats)
  (ok {
    total-manufacturers: (var-get total-manufacturers),
    total-products: (var-get total-products),
    total-claims: (var-get total-claims),
    next-product-id: (var-get next-product-id),
    next-claim-id: (var-get next-claim-id)
  })
)

