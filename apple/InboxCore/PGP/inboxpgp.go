// Package inboxpgp is the OpenPGP crypto InboxCore needs, on GopenPGP, in types gomobile can
// bind: key generation and inspection, signing, encryption, decryption with the signature
// status docs/pgp-contract.md describes, armor, and Argon2id. Every rule that isn't crypto (MIME,
// protected headers, which key to pick for an address) lives in Swift.
package inboxpgp

import (
	"bytes"
	"crypto"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/ProtonMail/go-crypto/openpgp/armor"
	pgpErrors "github.com/ProtonMail/go-crypto/openpgp/errors"
	"github.com/ProtonMail/go-crypto/openpgp/packet"
	openpgp "github.com/ProtonMail/go-crypto/openpgp/v2"
	pgpcrypto "github.com/ProtonMail/gopenpgp/v3/crypto"
	"github.com/ProtonMail/gopenpgp/v3/profile"
	"golang.org/x/crypto/argon2"
)

// Signature statuses, as web and the cache write them.
const (
	// StatusValid is a signature by a verification key that checks out.
	StatusValid = "valid"
	// StatusInvalid is a signature by a verification key that doesn't check out.
	StatusInvalid = "invalid"
	// StatusUnknownKey is a signature by none of the verification keys.
	StatusUnknownKey = "unknown-key"
	// StatusUnsigned is a message with no signature.
	StatusUnsigned = "unsigned"
)

// Failures of Decrypt and VerifyDetached, as web writes PgpError codes.
const (
	// FailureWrongKey is a message encrypted to none of the decryption keys.
	FailureWrongKey = "wrong-key"
	// FailureMalformed is damaged data, or data that isn't OpenPGP.
	FailureMalformed = "malformed"
)

const (
	privateKeyBlock = "PGP PRIVATE KEY BLOCK"
	publicKeyBlock  = "PGP PUBLIC KEY BLOCK"
	messageBlock    = "PGP MESSAGE"
	signatureBlock  = "PGP SIGNATURE"
	trustPacketTag  = 12
	secretKeyTag    = 5
	publicKeyTag    = 6
	argon2KeyLength = 32
)

// pgpProfile is GopenPGP's default (EdDSA legacy and ECDH Curve25519 v4 keys, AES-256) with
// SHA-512 signatures and no compression, as web and Android write.
func pgpProfile() *profile.Custom {
	custom := profile.Default()
	custom.Hash = crypto.SHA512
	custom.CompressionAlgorithm = packet.CompressionNone
	custom.CompressionConfiguration = nil
	return custom
}

func pgpHandle() *pgpcrypto.PGPHandle {
	return pgpcrypto.PGPWithProfile(pgpProfile())
}

func clockTime(unixTime int64) time.Time {
	if unixTime == 0 {
		return time.Now()
	}
	return time.Unix(unixTime, 0)
}

func unixOrNow(unixTime int64) int64 {
	return clockTime(unixTime).Unix()
}

// KeyPair is a new key pair: both halves armored, the private one unprotected.
type KeyPair struct {
	// PublicKey is the armored public key.
	PublicKey string
	// PrivateKey is the armored, unprotected private key.
	PrivateKey string
	// Fingerprint is the primary key's fingerprint, lower-case hex.
	Fingerprint string
}

// GenerateKey makes a key pair with one user id (`name <address>`, or `<address>` when name is
// empty) and no expiry: an EdDSA (Ed25519) primary key and an ECDH Curve25519 subkey, v4, made
// at unixTime (now when 0).
func GenerateKey(name, address string, unixTime int64) (*KeyPair, error) {
	key, err := pgpHandle().KeyGeneration().
		AddUserId(name, address).
		GenerationTime(unixOrNow(unixTime)).
		New().
		GenerateKey()
	if err != nil {
		return nil, err
	}
	private, err := key.Serialize()
	if err != nil {
		return nil, err
	}
	public, err := key.GetPublicKey()
	if err != nil {
		return nil, err
	}
	privateArmored, err := Armor(private, privateKeyBlock)
	if err != nil {
		return nil, err
	}
	publicArmored, err := Armor(public, publicKeyBlock)
	if err != nil {
		return nil, err
	}
	return &KeyPair{
		PublicKey:   publicArmored,
		PrivateKey:  privateArmored,
		Fingerprint: key.GetFingerprint(),
	}, nil
}

// Armor wraps bytes in an armored block of the given type ("PGP MESSAGE", "PGP PUBLIC KEY
// BLOCK"…) with no headers.
func Armor(data []byte, blockType string) (string, error) {
	var out bytes.Buffer
	writer, err := armor.Encode(&out, blockType, nil)
	if err != nil {
		return "", err
	}
	if _, err = writer.Write(data); err != nil {
		return "", err
	}
	if err = writer.Close(); err != nil {
		return "", err
	}
	out.WriteString("\n")
	return out.String(), nil
}

// Dearmor returns the bytes inside the first armored block of text.
func Dearmor(armored string) ([]byte, error) {
	block, err := armor.Decode(strings.NewReader(armored))
	if err != nil {
		return nil, err
	}
	return io.ReadAll(block.Body)
}

// binaryOf returns the bytes of armored data, or the data itself when it isn't armored.
func binaryOf(data []byte) ([]byte, error) {
	if bytes.HasPrefix(bytes.TrimLeft(data, " \t\r\n"), []byte("-----BEGIN PGP")) {
		return Dearmor(string(data))
	}
	return data, nil
}

// splitRings cuts binary key data into one byte string per key, each packet as written but with
// trust packets (which only a keyring keeps) left out.
func splitRings(data []byte) ([][]byte, error) {
	reader := packet.NewOpaqueReader(bytes.NewReader(data))
	var rings [][]byte
	var current *bytes.Buffer
	for {
		opaque, err := reader.Next()
		if err == io.EOF {
			break
		} else if err != nil {
			return nil, err
		}
		if opaque.Tag == trustPacketTag {
			continue
		}
		if opaque.Tag == publicKeyTag || opaque.Tag == secretKeyTag {
			current = &bytes.Buffer{}
			rings = append(rings, nil)
		}
		if current == nil {
			continue
		}
		if err = opaque.Serialize(current); err != nil {
			return nil, err
		}
		rings[len(rings)-1] = current.Bytes()
	}
	return rings, nil
}

type keyInfo struct {
	Fingerprint      string   `json:"fingerprint"`
	KeyIDs           []string `json:"keyIds"`
	Algorithm        int      `json:"algorithm"`
	Private          bool     `json:"private"`
	Locked           bool     `json:"locked"`
	UserIDs          []string `json:"userIds"`
	CertifiedUserIDs []string `json:"certifiedUserIds"`
	CanEncrypt       bool     `json:"canEncrypt"`
	Binary           []byte   `json:"binary"`
}

func keyIDHex(keyID uint64) string {
	return fmt.Sprintf("%016x", keyID)
}

func inspectEntity(entity *openpgp.Entity, binary []byte, now time.Time) keyInfo {
	config := &packet.Config{}
	info := keyInfo{
		Fingerprint:      hex.EncodeToString(entity.PrimaryKey.Fingerprint),
		KeyIDs:           []string{keyIDHex(entity.PrimaryKey.KeyId)},
		Algorithm:        int(entity.PrimaryKey.PubKeyAlgo),
		Private:          entity.PrivateKey != nil,
		UserIDs:          []string{},
		CertifiedUserIDs: []string{},
		Binary:           binary,
	}
	if entity.PrivateKey != nil && entity.PrivateKey.Encrypted {
		info.Locked = true
	}
	for _, subkey := range entity.Subkeys {
		info.KeyIDs = append(info.KeyIDs, keyIDHex(subkey.PublicKey.KeyId))
		if subkey.PrivateKey != nil && subkey.PrivateKey.Encrypted {
			info.Locked = true
		}
	}
	_, primaryErr := entity.VerifyPrimaryKey(now, config)
	for _, identity := range entity.Identities {
		info.UserIDs = append(info.UserIDs, identity.Name)
		if _, err := identity.Verify(now, config); err == nil && primaryErr == nil {
			info.CertifiedUserIDs = append(info.CertifiedUserIDs, identity.Name)
		}
	}
	_, info.CanEncrypt = entity.EncryptionKey(now, config)
	return info
}

// InspectKeys reads every key in armored or binary data and describes each as JSON: an array of
// {fingerprint, keyIds (primary then subkeys, hex), algorithm (the primary key's OpenPGP
// algorithm id), private, locked, userIds, certifiedUserIds (those with a valid
// self-certification at unixTime, on a primary key that isn't revoked or expired), canEncrypt
// (at unixTime), binary (base64 of its packets, trust packets left out)}. unixTime 0 is now. A
// key that can't be read is left out.
func InspectKeys(data []byte, unixTime int64) ([]byte, error) {
	binary, err := binaryOf(data)
	if err != nil {
		return nil, err
	}
	rings, err := splitRings(binary)
	if err != nil {
		return nil, err
	}
	now := clockTime(unixTime)
	infos := []keyInfo{}
	for _, ring := range rings {
		entity, err := openpgp.ReadEntity(packet.NewReader(bytes.NewReader(ring)))
		if err != nil {
			continue
		}
		infos = append(infos, inspectEntity(entity, ring, now))
	}
	return json.Marshal(infos)
}

// KeyList is a list of keys to encrypt to, sign with, decrypt with or verify against.
type KeyList struct {
	keyRing *pgpcrypto.KeyRing
}

// EmptyKeyList makes an empty key list (not named NewKeyList, which gomobile would bind as an
// initializer with conflicting nullability).
func EmptyKeyList() *KeyList {
	keyRing, _ := pgpcrypto.NewKeyRing(nil)
	return &KeyList{keyRing: keyRing}
}

// Add adds the first key of armored or binary data.
func (list *KeyList) Add(data []byte) error {
	binary, err := binaryOf(data)
	if err != nil {
		return err
	}
	key, err := pgpcrypto.NewKey(binary)
	if err != nil {
		return err
	}
	return list.keyRing.AddKey(key)
}

// Count is the number of keys in the list.
func (list *KeyList) Count() int {
	return list.keyRing.CountEntities()
}

// hasKeyID reports whether a key in the list has this key id, as its primary key or a subkey.
func (list *KeyList) hasKeyID(keyID uint64) bool {
	for _, key := range list.keyRing.GetKeys() {
		entity := key.GetEntity()
		if entity.PrimaryKey.KeyId == keyID {
			return true
		}
		for _, subkey := range entity.Subkeys {
			if subkey.PublicKey.KeyId == keyID {
				return true
			}
		}
	}
	return false
}

// Encrypt encrypts data to every recipient's encryption key as one armored message (SEIPD v1,
// AES-256, no compression), signed inside by every signer in order. text marks the literal data
// as UTF-8 text with text signatures; else it is binary. Keys are chosen and signatures made at
// unixTime (now when 0).
func Encrypt(data []byte, recipients *KeyList, signers *KeyList, text bool, unixTime int64) (string, error) {
	builder := pgpHandle().Encryption().
		Recipients(recipients.keyRing).
		SignTime(unixOrNow(unixTime))
	if signers != nil && signers.Count() > 0 {
		builder = builder.SigningKeys(signers.keyRing)
	}
	if text {
		builder = builder.Utf8()
	}
	handle, err := builder.New()
	if err != nil {
		return "", err
	}
	message, err := handle.Encrypt(data)
	if err != nil {
		return "", err
	}
	return Armor(message.Bytes(), messageBlock)
}

// SignDetached makes an armored detached binary signature over data by the first signer, made at
// unixTime (now when 0).
func SignDetached(data []byte, signer *KeyList, unixTime int64) (string, error) {
	handle, err := pgpHandle().Sign().
		SigningKeys(signer.keyRing).
		SignTime(unixOrNow(unixTime)).
		Detached().
		New()
	if err != nil {
		return "", err
	}
	signature, err := handle.Sign(data, pgpcrypto.Bytes)
	if err != nil {
		return "", err
	}
	return Armor(signature, signatureBlock)
}

// Decrypted is the outcome of Decrypt.
type Decrypted struct {
	// Data is the decrypted literal data; empty on failure.
	Data []byte
	// Status is the signature status: valid, invalid, unknown-key or unsigned.
	Status string
	// KeyID is the deciding signature's key id, hex; empty when unsigned.
	KeyID string
	// Failure is wrong-key or malformed when the message couldn't be opened, else empty.
	Failure string
	// Detail says what went wrong, for logs.
	Detail string
}

// Decrypt opens an armored or binary OpenPGP message with the decryption keys and checks its
// signatures against the verification keys: the first signature whose key id is one of theirs
// (primary or subkey) decides valid or invalid; unknown-key, with the first signature's key id,
// when none is. A message encrypted to none of the decryption keys fails with wrong-key; damaged
// data, or data without integrity protection, with malformed.
func Decrypt(message []byte, decryptionKeys *KeyList, verificationKeys *KeyList) *Decrypted {
	binary, err := binaryOf(message)
	if err != nil {
		return &Decrypted{Failure: FailureMalformed, Detail: err.Error()}
	}
	builder := pgpHandle().Decryption().
		DecryptionKeys(decryptionKeys.keyRing).
		DisableAutomaticTextSanitize()
	if verificationKeys != nil && verificationKeys.Count() > 0 {
		builder = builder.VerificationKeys(verificationKeys.keyRing)
	}
	handle, err := builder.New()
	if err != nil {
		return &Decrypted{Failure: FailureMalformed, Detail: err.Error()}
	}
	result, err := handle.Decrypt(binary, pgpcrypto.Bytes)
	if err != nil {
		if errors.Is(err, pgpErrors.ErrKeyIncorrect) {
			return &Decrypted{Failure: FailureWrongKey, Detail: err.Error()}
		}
		return &Decrypted{Failure: FailureMalformed, Detail: err.Error()}
	}
	status, keyID := decidingSignature(result.VerifyResult.Signatures, verificationKeys)
	return &Decrypted{Data: result.Bytes(), Status: status, KeyID: keyID}
}

func signatureKeyID(signature *packet.Signature) uint64 {
	if signature == nil || signature.IssuerKeyId == nil {
		return 0
	}
	return *signature.IssuerKeyId
}

// decidingSignature applies the contract's rule to verified signatures in message order.
func decidingSignature(signatures []*pgpcrypto.VerifiedSignature, verificationKeys *KeyList) (string, string) {
	if len(signatures) == 0 {
		return StatusUnsigned, ""
	}
	for _, signature := range signatures {
		keyID := signatureKeyID(signature.Signature)
		if verificationKeys == nil || !verificationKeys.hasKeyID(keyID) {
			continue
		}
		if signature.SignatureError == nil {
			return StatusValid, keyIDHex(keyID)
		}
		return StatusInvalid, keyIDHex(keyID)
	}
	return StatusUnknownKey, keyIDHex(signatureKeyID(signatures[0].Signature))
}

// Verification is the outcome of VerifyDetached.
type Verification struct {
	// Status is valid, invalid or unknown-key.
	Status string
	// KeyID is the deciding signature's key id, hex.
	KeyID string
	// Failure is malformed when the signature couldn't be read, else empty.
	Failure string
	// Detail says what went wrong, for logs.
	Detail string
}

// VerifyDetached checks an armored or binary detached signature over data against the
// verification keys, by the same rule as Decrypt. Without any signature packet it fails with
// malformed.
func VerifyDetached(data []byte, signature []byte, verificationKeys *KeyList) *Verification {
	binary, err := binaryOf(signature)
	if err != nil {
		return &Verification{Failure: FailureMalformed, Detail: err.Error()}
	}
	var signatures []*packet.Signature
	reader := packet.NewReader(bytes.NewReader(binary))
	for {
		parsed, err := reader.Next()
		if err == io.EOF {
			break
		} else if err != nil {
			return &Verification{Failure: FailureMalformed, Detail: err.Error()}
		}
		if found, ok := parsed.(*packet.Signature); ok {
			signatures = append(signatures, found)
		}
	}
	if len(signatures) == 0 {
		return &Verification{Failure: FailureMalformed, Detail: "no signature"}
	}
	for _, candidate := range signatures {
		keyID := signatureKeyID(candidate)
		if verificationKeys == nil || !verificationKeys.hasKeyID(keyID) {
			continue
		}
		var single bytes.Buffer
		if err := candidate.Serialize(&single); err != nil {
			return &Verification{Status: StatusInvalid, KeyID: keyIDHex(keyID), Detail: err.Error()}
		}
		handle, err := pgpHandle().Verify().VerificationKeys(verificationKeys.keyRing).New()
		if err != nil {
			return &Verification{Status: StatusInvalid, KeyID: keyIDHex(keyID), Detail: err.Error()}
		}
		result, err := handle.VerifyDetached(data, single.Bytes(), pgpcrypto.Bytes)
		if err != nil || result.SignatureError() != nil {
			return &Verification{Status: StatusInvalid, KeyID: keyIDHex(keyID)}
		}
		return &Verification{Status: StatusValid, KeyID: keyIDHex(keyID)}
	}
	return &Verification{Status: StatusUnknownKey, KeyID: keyIDHex(signatureKeyID(signatures[0]))}
}

// Argon2id derives a 32-byte key from a password and salt with Argon2id v1.3.
func Argon2id(password, salt []byte, memoryKiB, iterations, parallelism int) []byte {
	return argon2.IDKey(password, salt, uint32(iterations), uint32(memoryKiB), uint8(parallelism), argon2KeyLength)
}
