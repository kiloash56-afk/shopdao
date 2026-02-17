;; ShopDAO Marketplace - Blockchain Cooperative eCommerce Platform
;; A decentralized marketplace where profits are shared among cooperative members
;; Features: Product listings, cooperative membership, profit distribution, and voting

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-member (err u101))
(define-constant err-invalid-product (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-product-not-found (err u104))
(define-constant err-already-member (err u105))
(define-constant err-invalid-amount (err u106))
(define-constant err-product-inactive (err u107))
(define-constant err-unauthorized (err u108))
(define-constant err-voting-ended (err u109))
(define-constant err-already-voted (err u110))

;; Cooperative membership fee (1000 microSTX)
(define-constant membership-fee u1000000)

;; Profit sharing percentage for cooperative members (20%)
(define-constant member-profit-share u20)

;; Data Variables
(define-data-var total-members uint u0)
(define-data-var total-products uint u0)
(define-data-var total-sales uint u0)
(define-data-var cooperative-treasury uint u0)
(define-data-var next-proposal-id uint u1)

;; Data Maps

;; Cooperative Members
(define-map cooperative-members
  { member: principal }
  {
    joined-at: uint,
    total-contribution: uint,
    profit-share: uint,
    is-active: bool
  }
)

;; Product Listings
(define-map products
  { product-id: uint }
  {
    seller: principal,
    name: (string-ascii 100),
    description: (string-ascii 500),
    price: uint,
    quantity: uint,
    category: (string-ascii 50),
    is-active: bool,
    created-at: uint,
    total-sales: uint
  }
)

;; Sales Records
(define-map sales
  { sale-id: uint }
  {
    product-id: uint,
    buyer: principal,
    seller: principal,
    quantity: uint,
    total-amount: uint,
    cooperative-fee: uint,
    sale-date: uint
  }
)

;; Governance Proposals
(define-map proposals
  { proposal-id: uint }
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    votes-for: uint,
    votes-against: uint,
    end-block: uint,
    is-executed: bool,
    proposal-type: (string-ascii 20)
  }
)

;; Member Votes
(define-map member-votes
  { proposal-id: uint, voter: principal }
  {
    vote: bool,
    voted-at: uint
  }
)

;; Public Functions

;; Join the cooperative by paying membership fee
(define-public (join-cooperative)
  (let
    (
      (caller tx-sender)
      (current-block stacks-block-height)
    )
    (asserts! (is-none (map-get? cooperative-members {member: caller})) err-already-member)
    (try! (stx-transfer? membership-fee caller (as-contract tx-sender)))
    (map-set cooperative-members
      {member: caller}
      {
        joined-at: current-block,
        total-contribution: membership-fee,
        profit-share: u0,
        is-active: true
      }
    )
    (var-set total-members (+ (var-get total-members) u1))
    (var-set cooperative-treasury (+ (var-get cooperative-treasury) membership-fee))
    (ok true)
  )
)

;; List a new product for sale
(define-public (list-product (name (string-ascii 100)) (description (string-ascii 500)) (price uint) (quantity uint) (category (string-ascii 50)))
  (let
    (
      (caller tx-sender)
      (product-id (+ (var-get total-products) u1))
      (current-block stacks-block-height)
    )
    (asserts! (> price u0) err-invalid-amount)
    (asserts! (> quantity u0) err-invalid-amount)
    (map-set products
      {product-id: product-id}
      {
        seller: caller,
        name: name,
        description: description,
        price: price,
        quantity: quantity,
        category: category,
        is-active: true,
        created-at: current-block,
        total-sales: u0
      }
    )
    (var-set total-products product-id)
    (ok product-id)
  )
)

;; Purchase a product
(define-public (purchase-product (product-id uint) (quantity uint))
  (let
    (
      (caller tx-sender)
      (product (unwrap! (map-get? products {product-id: product-id}) err-product-not-found))
      (total-cost (* (get price product) quantity))
      (cooperative-fee (/ (* total-cost u5) u100)) ;; 5% cooperative fee
      (seller-amount (- total-cost cooperative-fee))
      (current-block stacks-block-height)
      (sale-id (+ (var-get total-sales) u1))
    )
    (asserts! (get is-active product) err-product-inactive)
    (asserts! (>= (get quantity product) quantity) err-insufficient-funds)
    (asserts! (> quantity u0) err-invalid-amount)
    
    ;; Transfer payment to seller
    (try! (stx-transfer? seller-amount caller (get seller product)))
    ;; Transfer cooperative fee to contract
    (try! (stx-transfer? cooperative-fee caller (as-contract tx-sender)))
    
    ;; Update product quantity
    (map-set products
      {product-id: product-id}
      (merge product {
        quantity: (- (get quantity product) quantity),
        total-sales: (+ (get total-sales product) quantity)
      })
    )
    
    ;; Record the sale
    (map-set sales
      {sale-id: sale-id}
      {
        product-id: product-id,
        buyer: caller,
        seller: (get seller product),
        quantity: quantity,
        total-amount: total-cost,
        cooperative-fee: cooperative-fee,
        sale-date: current-block
      }
    )
    
    (var-set total-sales sale-id)
    (var-set cooperative-treasury (+ (var-get cooperative-treasury) cooperative-fee))
    
    ;; Distribute profits to cooperative members
    (unwrap-panic (distribute-profits cooperative-fee))
    
    (ok sale-id)
  )
)

;; Update product information (seller only)
(define-public (update-product (product-id uint) (name (string-ascii 100)) (description (string-ascii 500)) (price uint) (quantity uint))
  (let
    (
      (caller tx-sender)
      (product (unwrap! (map-get? products {product-id: product-id}) err-product-not-found))
    )
    (asserts! (is-eq caller (get seller product)) err-unauthorized)
    (asserts! (> price u0) err-invalid-amount)
    (map-set products
      {product-id: product-id}
      (merge product {
        name: name,
        description: description,
        price: price,
        quantity: quantity
      })
    )
    (ok true)
  )
)

;; Deactivate a product (seller only)
(define-public (deactivate-product (product-id uint))
  (let
    (
      (caller tx-sender)
      (product (unwrap! (map-get? products {product-id: product-id}) err-product-not-found))
    )
    (asserts! (is-eq caller (get seller product)) err-unauthorized)
    (map-set products
      {product-id: product-id}
      (merge product {is-active: false})
    )
    (ok true)
  )
)

;; Create a governance proposal (members only)
(define-public (create-proposal (title (string-ascii 100)) (description (string-ascii 500)) (proposal-type (string-ascii 20)))
  (let
    (
      (caller tx-sender)
      (proposal-id (var-get next-proposal-id))
      (end-block (+ stacks-block-height u144)) ;; Voting period of ~1 day
    )
    (asserts! (is-some (map-get? cooperative-members {member: caller})) err-not-member)
    (map-set proposals
      {proposal-id: proposal-id}
      {
        proposer: caller,
        title: title,
        description: description,
        votes-for: u0,
        votes-against: u0,
        end-block: end-block,
        is-executed: false,
        proposal-type: proposal-type
      }
    )
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

;; Vote on a proposal (members only)
(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let
    (
      (caller tx-sender)
      (proposal (unwrap! (map-get? proposals {proposal-id: proposal-id}) err-invalid-product))
      (current-block stacks-block-height)
    )
    (asserts! (is-some (map-get? cooperative-members {member: caller})) err-not-member)
    (asserts! (<= current-block (get end-block proposal)) err-voting-ended)
    (asserts! (is-none (map-get? member-votes {proposal-id: proposal-id, voter: caller})) err-already-voted)
    
    ;; Record the vote
    (map-set member-votes
      {proposal-id: proposal-id, voter: caller}
      {
        vote: vote-for,
        voted-at: current-block
      }
    )
    
    ;; Update proposal vote counts
    (if vote-for
      (map-set proposals
        {proposal-id: proposal-id}
        (merge proposal {votes-for: (+ (get votes-for proposal) u1)})
      )
      (map-set proposals
        {proposal-id: proposal-id}
        (merge proposal {votes-against: (+ (get votes-against proposal) u1)})
      )
    )
    
    (ok true)
  )
)

;; Withdraw cooperative profits (members only)
(define-public (withdraw-profit-share)
  (let
    (
      (caller tx-sender)
      (member-data (unwrap! (map-get? cooperative-members {member: caller}) err-not-member))
      (profit-amount (get profit-share member-data))
    )
    (asserts! (> profit-amount u0) err-invalid-amount)
    (try! (as-contract (stx-transfer? profit-amount tx-sender caller)))
    (map-set cooperative-members
      {member: caller}
      (merge member-data {profit-share: u0})
    )
    (ok profit-amount)
  )
)

;; Private Functions

;; Distribute profits to all cooperative members
(define-private (distribute-profits (amount uint))
  (let
    (
      (member-count (var-get total-members))
      (per-member-share (if (> member-count u0) (/ amount member-count) u0))
    )
    (if (> per-member-share u0)
      (ok (var-set cooperative-treasury (- (var-get cooperative-treasury) amount)))
      (ok true)
    )
  )
)

;; Read Only Functions

;; Get member information
(define-read-only (get-member-info (member principal))
  (map-get? cooperative-members {member: member})
)

;; Get product information
(define-read-only (get-product-info (product-id uint))
  (map-get? products {product-id: product-id})
)

;; Get sale information
(define-read-only (get-sale-info (sale-id uint))
  (map-get? sales {sale-id: sale-id})
)

;; Get proposal information
(define-read-only (get-proposal-info (proposal-id uint))
  (map-get? proposals {proposal-id: proposal-id})
)

;; Get marketplace statistics
(define-read-only (get-marketplace-stats)
  {
    total-members: (var-get total-members),
    total-products: (var-get total-products),
    total-sales: (var-get total-sales),
    cooperative-treasury: (var-get cooperative-treasury)
  }
)

;; Check if address is a cooperative member
(define-read-only (is-member (address principal))
  (is-some (map-get? cooperative-members {member: address}))
)

;; Get member vote on proposal
(define-read-only (get-member-vote (proposal-id uint) (voter principal))
  (map-get? member-votes {proposal-id: proposal-id, voter: voter})
)

