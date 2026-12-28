//
// PREPARE GENOME
//

// Initialize channels based on params or indices that were just built
// Each index is built only when its path is not given

include { GUNZIP as GUNZIP_FASTA } from '../../../modules/nf-core/gunzip/main'
include { BWAMEM3_INDEX } from '../../../modules/nf-core/bwamem3/index/main'
include { SAMTOOLS_FAIDX } from '../../../modules/nf-core/samtools/faidx/main'
include { SAMTOOLS_DICT } from '../../../modules/nf-core/samtools/dict/main'

workflow PREPARE_GENOME {
    take:
    fasta        // channel: [mandatory] fasta
    bwamem3_in   // path: [optional] bwa-mem3 index
    dict_in      // path: [optional] dict
    fasta_fai_in // path: [optional] fasta index

    main:
    versions = channel.empty()

    // samtools faidx cannot read gzip, and the memory of BWAMEM3_INDEX depends on the uncompressed size
    fasta.branch { _meta, reference ->
        gzipped: reference.name.endsWith('.gz')
        plain: true
    }.set { ch_input }
    GUNZIP_FASTA(ch_input.gzipped)
    ch_fasta = ch_input.plain.mix(GUNZIP_FASTA.out.gunzip).collect()

    // Take the size for the memory of BWAMEM3_INDEX from the source: Nextflow makes the command, which has the memory limit,
    // before it has downloaded a remote FASTA
    BWAMEM3_INDEX(ch_fasta.filter { !bwamem3_in }.map { meta, f -> [meta + [fasta_size: f.size()], f] })
    SAMTOOLS_FAIDX(ch_fasta.filter { !fasta_fai_in }.map { meta, f -> [meta, f, []] }, false)
    SAMTOOLS_DICT(ch_fasta.filter { !dict_in })

    emit:
    fasta = ch_fasta // channel: [ meta, uncompressed fasta ]
    bwamem3 = BWAMEM3_INDEX.out.index.map { meta, index -> [meta.findAll { key, _value -> key != 'fasta_size' }, index] }.collect() // path: bwamem3/*
    dict = SAMTOOLS_DICT.out.dict.collect() // path: genome.fasta.dict
    fasta_fai = SAMTOOLS_FAIDX.out.fai.collect() // path: genome.fasta.fai
    versions // channel: [ versions.yml ]
}
