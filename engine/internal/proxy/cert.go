package proxy

import (
	"crypto/rand"
	"crypto/rsa"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"fmt"
	"math/big"
	"os"
	"path/filepath"
	"strings"
	"time"
)

const (
	RootCACommonName = "ProxyCore Internal Root CA"
)

// RootCAPaths returns `~/.proxycore/ca.crt` and `~/.proxycore/ca.key`.
func RootCAPaths() (certPath, keyPath string, err error) {
	return RootCAPathsInDir("")
}

// RootCAPathsInDir returns `<dataDir>/ca.crt` and `<dataDir>/ca.key`, falling back to `~/.proxycore` if dataDir is empty.
func RootCAPathsInDir(dataDir string) (certPath, keyPath string, err error) {
	dir := strings.TrimSpace(dataDir)
	if dir == "" {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", "", fmt.Errorf("resolve home directory: %w", err)
		}
		dir = filepath.Join(home, ".proxycore")
	}
	return filepath.Join(dir, "ca.crt"), filepath.Join(dir, "ca.key"), nil
}

// EnsureRootCA loads an existing Root CA or generates a new 2048-bit RSA CA in `~/.proxycore`.
func EnsureRootCA() (tlsCert tls.Certificate, certPath string, keyPath string, err error) {
	return EnsureRootCAInDir("")
}

// EnsureRootCAInDir loads an existing Root CA or generates a new 2048-bit RSA CA in dataDir.
func EnsureRootCAInDir(dataDir string) (tlsCert tls.Certificate, certPath string, keyPath string, err error) {
	certPath, keyPath, err = RootCAPathsInDir(dataDir)
	if err != nil {
		return tls.Certificate{}, "", "", err
	}

	if fileExists(certPath) && fileExists(keyPath) {
		cert, loadErr := tls.LoadX509KeyPair(certPath, keyPath)
		if loadErr == nil {
			if cert.Leaf == nil && len(cert.Certificate) > 0 {
				cert.Leaf, _ = x509.ParseCertificate(cert.Certificate[0])
			}
			return cert, certPath, keyPath, nil
		}
	}

	if err := os.MkdirAll(filepath.Dir(certPath), 0o755); err != nil {
		return tls.Certificate{}, "", "", fmt.Errorf("create CA directory: %w", err)
	}

	privKey, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		return tls.Certificate{}, "", "", fmt.Errorf("generate RSA key: %w", err)
	}

	serialLimit := new(big.Int).Lsh(big.NewInt(1), 128)
	serialNumber, err := rand.Int(rand.Reader, serialLimit)
	if err != nil {
		return tls.Certificate{}, "", "", fmt.Errorf("generate serial number: %w", err)
	}

	now := time.Now()
	template := x509.Certificate{
		SerialNumber: serialNumber,
		Subject: pkix.Name{
			CommonName:   RootCACommonName,
			Organization: []string{"ProxyCore Internal"},
		},
		NotBefore:             now.Add(-24 * time.Hour),
		NotAfter:              now.AddDate(10, 0, 0),
		KeyUsage:              x509.KeyUsageCertSign | x509.KeyUsageCRLSign | x509.KeyUsageDigitalSignature,
		BasicConstraintsValid: true,
		IsCA:                  true,
		MaxPathLenZero:        true,
	}

	derBytes, err := x509.CreateCertificate(rand.Reader, &template, &template, &privKey.PublicKey, privKey)
	if err != nil {
		return tls.Certificate{}, "", "", fmt.Errorf("create CA certificate: %w", err)
	}

	certPEM := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: derBytes})
	keyPEM := pem.EncodeToMemory(&pem.Block{Type: "RSA PRIVATE KEY", Bytes: x509.MarshalPKCS1PrivateKey(privKey)})

	if err := os.WriteFile(certPath, certPEM, 0o644); err != nil {
		return tls.Certificate{}, "", "", fmt.Errorf("write ca.crt: %w", err)
	}
	if err := os.WriteFile(keyPath, keyPEM, 0o600); err != nil {
		return tls.Certificate{}, "", "", fmt.Errorf("write ca.key: %w", err)
	}

	cert, err := tls.X509KeyPair(certPEM, keyPEM)
	if err != nil {
		return tls.Certificate{}, "", "", fmt.Errorf("parse generated CA keypair: %w", err)
	}
	if len(cert.Certificate) > 0 {
		cert.Leaf, _ = x509.ParseCertificate(cert.Certificate[0])
	}
	return cert, certPath, keyPath, nil
}

func fileExists(path string) bool {
	info, err := os.Stat(path)
	return err == nil && !info.IsDir()
}
